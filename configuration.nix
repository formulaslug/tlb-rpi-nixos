{ inputs, lib, config, pkgs, crossPkgsAarch64, ... }: {
  ### SD-Card Image Builder Options

  # Don't bother zstd compressing SD card image, takes too long
  sdImage.compressImage = false;

  sdImage.rootVolumeLabel = "NIXOS_ROOT";
  sdImage.firmwarePartitionName = "FIRMWARE";

  # Note: Commands below will populate / by placing files in ./files.
  sdImage.populateRootCommands = ''
    mkdir -p ./files/boot
    ln -snf ${config.system.build.toplevel}/init ./files/boot/init
  '';
  # ${config.boot.loader.generic-extlinux-compatible.populateCmd} -c ${config.system.build.toplevel} -d ./files/boot

  # Based on https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/installer/sd-card/sd-image-aarch64.nix#L79
  # Note: Commands below will populate /boot/firmware by placing files in ./firmware.
  # Note: We use rpi's kernel source which builds all the relevant .dtb firmware
  # files already so we don't need to copy them again like sd-image-aarch64.nix
  # does
  sdImage.populateFirmwareCommands = ''
    # Install proprietary firmware components (raspberrypifw)
    cp ${pkgs.raspberrypifw}/share/raspberrypi/boot/{bootcode.bin,fixup*.dat,start*.elf} firmware/

    # # Install bootloader (u-boot for aarch64)
    # cp ${pkgs.ubootRaspberryPiAarch64}/u-boot.bin firmware/
    # Install our kernel image here so we can skip using a bootloader
    cp ${config.boot.kernelPackages.kernel}/Image firmware/

    # Add the config.txt
    cp ${./config.txt} firmware/config.txt

    # Add the cmdline.txt
    echo "${lib.concatStringsSep " " config.boot.kernelParams}" > firmware/cmdline.txt

    # Add the built DTB files from the kernel output to firmware so the
    # start.elf gpu firmware can load them
    cp ${config.boot.kernelPackages.kernel}/dtbs/broadcom/* firmware/
    cp -r ${config.boot.kernelPackages.kernel}/dtbs/overlays firmware/overlays
    cp ${./morse-spi.dtbo} firmware/overlays
  '';

  # Kernel image + all the dtbs and firmware is >30MB
  sdImage.firmwareSize = 96;


  ### NixOS Options

  # Some inspiration taken from:
  # https://github.com/plmercereau/nixos-pi-zero-2
  # https://kittenlabs.de/blog/2024/09/01/extreme-pi-boot-optimization
  # https://github.com/Manawyrm/SolarCamPi-Buildroot/blob/v2/buildroot/board/raspberrypi0w/config.txt

  # Since we yeeted initrd and the bootloader we have to use a custom boot setup
  # script to install the new generation
  system.build.installBootLoader = pkgs.writeShellScript "setup-rpi-boot" ''
    # Script executed by `switch-to-configuration` with $1=/path/to/nixos-system
    system="$1"

    export PATH="${pkgs.coreutils}/bin"

    echo "Running setup-rpi-boot for new generation ($system)"
    set -x

    # Update init script
    ln -snf "$system/init" /boot/init

    # Update kernel image
    cp -f "$system/kernel" /boot/firmware/Image.new
    mv -f /boot/firmware/Image.new /boot/firmware/Image

    # Update the config.txt
    cp ${./config.txt} /boot/firmware/config.txt

    # Update the cmdline.txt
    echo "${lib.concatStringsSep " " config.boot.kernelParams}" > /boot/firmware/cmdline.txt

    # Update DTB files
    cp -f ${config.boot.kernelPackages.kernel}/dtbs/broadcom/* /boot/firmware/
    cp -f -r ${config.boot.kernelPackages.kernel}/dtbs/overlays /boot/firmware/overlays
    cp ${./morse-spi.dtbo} /boot/firmware/overlays

    set +x

  '';

  system.stateVersion = "26.11";

  # Disable bootloaders, RPIs boot firmware will load linux directly. This
  # requires some work to make generations switch and behave correctly
  boot.loader.grub.enable = false;
  boot.loader.generic-extlinux-compatible.enable = false;
  # Disable initrd, we don't need it
  boot.initrd.enable = false;

  boot.consoleLogLevel = 7;
  boot.kernelParams = [
    # todo: are these right?
    # "console=ttyS0,115200n8"
    # "console=ttyAMA0,115200n8"
    # "console=tty0"
    "console=ttyGS0,115200n8"
    # "console=serial0,115200" "console=tty1"
    # "earlycon=uart8250,mmio32,0x3f215040" # This is only visible on the physical uart pins, not USB

    # Appends "-02" to the firmware partition uuid, which will equal the root
    # partition uuid
    "root=PARTUUID=${builtins.substring (2) (-1) (lib.toUpper config.sdImage.firmwarePartitionID)}-02"
    "rootfstype=ext4"
    "rootwait"

    # /boot/init is symlinked to ${config.system.build.toplevel}/init
    "init=/boot/init"
  ];

  # Let the proprietary GPU firmware load the DTB files in /boot/firmware and
  # apply config.txt dtoverlays instead of nixos loading them via the bootloader
  # which overrides the standard rpi gpu startup process. DTB files are copied
  # from kernel build output into the firmware partition
  # Eventually we could try embedding the dtoverlays statically here with ovmerge
  hardware.deviceTree = {
    enable = false;
  };

  # Prevent Nix from adding noauto/nofail to this partition so it always mounts
  fileSystems."/boot/firmware".options = lib.mkForce [ "defaults " ];
  # # Saves ~1s boot time but will not catch corruptions # re-enable when everything is readonly except logs partition
  # fileSystems."/boot/firmware".noCheck = true;

  # journald don't bother rotating and storing to disk all the time
  services.journald.settings.Journal.Storage = "volatile";

  # Networking configurations
  networking = {
    usePredictableInterfaceNames = true;
    useDHCP = false;
    wireless.enable = false;
    firewall.allowedUDPPorts = [ 67 ]; # DHCPServer
  };
  systemd.network = {
    enable = true;
    wait-online.enable = false;
    networks."10-wlan0-ap" = {
      matchConfig.Name = "wlan0";
      address = [ "192.168.7.1/24" ];
      networkConfig = {
        DHCPServer = true;
        IPv4Forwarding = false;
      };
      dhcpServerConfig = {
        PoolOffset = 10;
        PoolSize = 100;
        EmitDNS = false;
        EmitRouter = false;
      };
    };
  };
  services.hostapd = {
    enable = true;
    radios.wlan0 = {
      band = "2g";
      channel = 6;
      driver = "nl80211";
      countryCode = "US";
      wifi4.enable = true;
      wifi4.capabilities = [ "HT40" "SHORT-GI-20" ];

      networks.wlan0 = {
        ssid = config.networking.hostName;
        authentication.mode = "none";
        apIsolate = true;

        settings = {
          # macaddr_acl = 0;
          ignore_broadcast_ssid = 0;
        };
      };
    };
  };

  # sshd
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = true; # true is not recommended for obvious reasons, but fuck it
    };

    startWhenNeeded = true; # save ~500ms boot
  };

  # NTP time sync - disable unless we wanna connect tlb pi to the internet
  services.timesyncd.enable = false;

  users.users."slug" = {
    isNormalUser = true;
    home = "/home/slug";
    description = "Slug";
    extraGroups = [ "wheel" ];
    initialPassword = "password";
  };

  services.getty.autologinUser = "slug";

  # Allow to upload new generations through ssh with slug user account
  nix.settings.trusted-users = [ "slug" ];

  networking.hostName = "tel-onboard"; # tel-receiver

  hardware = {
    enableRedistributableFirmware = lib.mkForce false;

    firmware = [
      # Keep this to make sure wifi works
      pkgs.raspberrypiWirelessFirmware

      (pkgs.callPackage ./morse_firmware.nix { })
    ];
    firmwareCompression = "none"; # save some boot time hopefully
  };

  # FUTURE: These would reduce SD card image size by 500MB by not copying
  # nixpkgs source into the image, but they make nix run nixpkgs#hello work
  nixpkgs.flake.setFlakeRegistry = false;
  nixpkgs.flake.setNixPath = false;
  system.tools.nixos-rebuild.enable = false; # no python dep
  system.tools.nixos-enter.enable = false;
  system.tools.nixos-option.enable = false;
  system.tools.nixos-install.enable = false;
  system.tools.nixos-version.enable = false;
  system.tools.nixos-build-vms.enable = false;
  system.tools.nixos-generate-config.enable = false;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # add flake inputs as registrys to make nix3 commands consistent with the flake
  nix.registry = lib.mapAttrs (_: value: { flake = value; }) inputs;
  # add flake inputs to system's legacy channels to make legacy nix- commands consistent too
  nix.nixPath = lib.mapAttrsToList (key: value: "${key}=${value.to.path}") config.nix.registry;


  # Save space hopefully
  documentation.enable = false;

  environment.defaultPackages = lib.mkForce [ ]; # some junk in here by default
  # buildPlatform defaults to hostPlatform so this fetches from aarch64 cache
  environment.systemPackages = with pkgs; [
    gitMinimal
    vim
    btop
    file
    curl
    lsof
    # raspi-utils # kinda big, but want vclog :/
  ];

  # Custom RPI Linux Kernel. Notes:
  # - We use a linuxManualConfig so we can pass our own configfile curated
  # with menuconfig.
  # - We use crossPkgsAarch64 for this specifically to instruct Nix to
  # cross compile it from our native buildPlatform to aarch64 instead of
  # trying to emulate a native aarch64 compiler when it doesn't find this
  # kernel in the binary cache.
  # - Somewhat loosely based on https://github.com/NixOS/nixos-hardware/blob/master/raspberry-pi/common/kernel.nix
  #
  # Instructions for entering the shell with this kernel source to play with
  # defconfig:
  # - mkdir tmp && cd tmp
  # - nix-shell -p ncurses pkg-config
  # - nix develop ..#nixosConfigurations.x86_64-linux.tlb-pi02w-x64-builder.config.boot.kernelPackages.kernel
  # - unpackPhase
  # - cd source
  # - patchPhase
  # - make ARCH=arm64 bcm2711_defconfig
  # - make ARCH=arm64 menuconfig
  # - cp .config ../path/to/tlb-rpi-nixos/bcm2711_defconfig_superminimal
  # note: overlays in ./arch/arm/boot/dts/overlays/, ./arch/arm/boot/dts/broadcom/
  boot.kernelPackages =
    let
      # modDirVersion = "6.18.70-v8"; # "6.18.65-v8";
      # rev = "ba32401d1a428be5a16e4900d03ec8334f8e5a42"; # "stable_20261127";
      # kernel = crossPkgsAarch64.linuxManualConfig {
      #   pname = "linux-rpi";
      #   version = "${modDirVersion}-${builtins.substring 0 7 rev}";
      #   inherit modDirVersion;
      #   src = pkgs.fetchFromGitHub {
      #     owner = "raspberrypi";
      #     repo = "linux";
      #     hash = "sha256-pT8gauwd7GYIxH3wi0kA4xeXZgt+Rw+/iY3Iacwuork=";
      #     inherit rev;
      #   };
      #
      #   configfile = ./bcm2711_defconfig_superminimal;
      #
      #   features = { efiBootStub = false; };
      #
      #   kernelPatches = with crossPkgsAarch64.kernelPatches; [
      #     bridge_stp_helper
      #     request_key_helper
      #   ];
      # };
      modDirVersion = "6.6.31-v8";
      rev = "c7147278060ee31c07f4d49fa85eb0aef23aa09f"; # mm/rpi-6.6.31/mm6108-2.3.x
      kernel = crossPkgsAarch64.linuxManualConfig {
        pname = "linux-rpi";
        version = "${modDirVersion}-${builtins.substring 0 7 rev}";
        inherit modDirVersion;
        src = pkgs.fetchFromGitHub {
          owner = "MorseMicro";
          repo = "rpi-linux";
          hash = "sha256-QPQm9hEvyeYntTN6fEJm5HQxP/Q+Sw+T+CgPxaBd46g=";
          inherit rev;
        };

        configfile = ./bcm2711_defconfig_superminimal;

        features = { efiBootStub = false; };

        kernelPatches = with crossPkgsAarch64.kernelPatches; [
          bridge_stp_helper
          request_key_helper
        ];
      };
    in
    crossPkgsAarch64.linuxPackagesFor kernel;

  boot.extraModulePackages = [
    # Loaded by device tree overlay
    (config.boot.kernelPackages.callPackage ./morse_driver.nix { })
  ];

  # fix the following error :
  # modprobe: FATAL: Module ahci not found in directory
  # https://github.com/NixOS/nixpkgs/issues/154163#issuecomment-1350599022
  nixpkgs.overlays = [
    (_final: super: {
      makeModulesClosure = x: super.makeModulesClosure (x // {
        allowMissing = true;
      });
    })
  ];

}


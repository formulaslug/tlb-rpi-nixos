{ inputs, lib, config, pkgs, crossPkgsAarch64, ... }: {
  system.stateVersion = "26.11";

  # # Use u-boot instead of grub
  # Disable bootloaders, RPIs boot firmware will load linux directly
  boot.loader = {
    grub.enable = false;
    generic-extlinux-compatible.enable = false;
  };
  boot.initrd.enable = false;

  boot.consoleLogLevel = 7;
  boot.kernelParams = [
    # todo: are these right?
    "console=ttyS0,115200n8"
    "console=ttyAMA0,115200n8"
    "console=tty0"
    "console=ttyGS0,115200n8"
    # console=serial0,115200 console=tty1
    "earlycon=uart8250,mmio32,0x3f215040" # This is only visible on the physical uart pins, not USB

    # Add "-02" to the firmware partition uuid, which will equal the root
    # partition uuid
    "root=PARTUUID=${builtins.substring (2) (-1) (lib.toUpper config.sdImage.firmwarePartitionID)}-02"
    "rootfstype=ext4"
    "rootwait"

    # /boot/init is symlinked to ${config.system.build.toplevel}/init in
    # sdImage.populateRootCommands
    "init=/boot/init"
  ];

  # security.lsm = [];

  # # Don't compress the initramfs, saves some boot time (also disabled kernel
  # # compression suport)
  # boot.initrd.compressor = "cat";

  # Don't bother zstd compressing SD card image, takes too long
  sdImage.compressImage = false;
  # Taken from https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/installer/sd-card/sd-image-aarch64.nix#L110
  # Note: Commands below will populate / by placing files in ./files
  sdImage.populateRootCommands = ''
    mkdir -p ./files/boot
    ln -s ${config.system.build.toplevel}/init ./files/boot/init
  '';
  # mkdir -p ./files/boot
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
  '';

  # Let the proprietary GPU firmware load the DTB files and apply config.txt
  # dtoverlays instead of nixos loading them via the bootloader which overrides
  # the standard rpi gpu startup process. DTB files are copied from kernel build
  # output into the firmware partition in sdImage.populateFirmwareCommands
  hardware.deviceTree.enable = false;

  # Preference
  sdImage.rootVolumeLabel = "NIXOS_ROOT";
  sdImage.firmwarePartitionName = "FIRMWARE";

  # Kernel image + all the dtbs and firmware is >30MB
  sdImage.firmwareSize = 64;
  # Prevent Nix from adding noauto/nofail to this partition so it always mounts
  fileSystems."/boot/firmware".options = lib.mkForce [ "defaults "];

  networking = {
    usePredictableInterfaceNames = true;
    useDHCP = false;
    wireless.enable = false;
    # interfaces."wlan0".useDHCP = true;
    # wireless = {
    #   enable = true;
    #   interfaces = [ "wlan0" ];
    #   networks = {
    #     # ! Change the following to connect to your own network
    #     # "<ssid>" = {
    #     #   psk = "<ssid-key>";
    #     # };
    #   };
    # };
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
        EmitRouter = true;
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
      wifi4.capabilities = ["HT40" "SHORT-GI-20"];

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

  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = true; # true is not recommended for obvious reasons, but fuck it
    };

  };

  # NTP time sync
  services.timesyncd.enable = true;

  # Change the following configuration
  users.users.slug = {
    isNormalUser = true;
    home = "/home/slug";
    description = "Slug";
    extraGroups = [ "wheel" "networkmanager" ];
    initialPassword = "password";
  };

  # Allow to upload new generations through ssh with slug user account
  nix.settings.trusted-users = [ "slug" ];

  #services.getty.autologinUser = "slug";

  networking.hostName = "tel-onboard"; # tel-receiver

  hardware = {
    enableRedistributableFirmware = lib.mkForce false;

    firmware = [ pkgs.raspberrypiWirelessFirmware ]; # Keep this to make sure wifi works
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

  environment.defaultPackages = lib.mkForce [ ];
  # buildPlatform defaults to hostPlatform so this fetches from aarch64 cache
  environment.systemPackages = with pkgs; [
    gitMinimal
    vim
    btop
    file
    curl
    lsof
  ];

  boot = {
    # Pi Zero 2 W is basically a trimmed down Pi 3, kernels are identical
    kernelPackages =
      let
        # rpi-kernel = crossPkgsAarch64.callPackage "${inputs.nixos-hardware}/raspberry-pi/common/kernel.nix" { rpiVersion = 3; };

        modDirVersion = "6.18.65-v8";
        tag = "stable_20261127";

        kernel = crossPkgsAarch64.linuxManualConfig {
          pname = "linux-rpi";
          version = "${modDirVersion}-${tag}";
          inherit modDirVersion;
          src = pkgs.fetchFromGitHub {
            owner = "raspberrypi";
            repo = "linux";
            hash = "sha256-VbyXdyMxhWvNv3GGJvs0D330xzc1pwP6IpXpe2Q/o4g=";
            inherit tag;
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

    # initrd.availableKernelModules = [
    #   "xhci_pci"
    #   "usbhid"
    #   "usb_storage"
    # ];
  };

  # fix the following error :
  # modprobe: FATAL: Module ahci not found in directory
  # https://github.com/NixOS/nixpkgs/issues/154163#issuecomment-1350599022
  nixpkgs.overlays = [
    (_final: super: {
      makeModulesClosure = x: super.makeModulesClosure (x // { allowMissing = true; });
    })
  ];

}

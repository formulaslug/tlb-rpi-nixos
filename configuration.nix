{ lib, config, pkgs, crossPkgsAarch64, ... }: {
  system.stateVersion = "26.11";

  # Use u-boot instead of grub
  boot.loader = {
    grub.enable = false;
    generic-extlinux-compatible.enable = true;
  };
  boot.consoleLogLevel = 7;
  boot.kernelParams = [
    # todo: are these right?
    "console=ttyS0,115200n8"
    "console=ttyAMA0,115200n8"
    "console=tty0"
    "console=ttyGS0,115200n8"
    # console=serial0,115200 console=tty1
    "earlycon=uart8250,mmio32,0x3f215040" # This is only visible on the physical uart pins, not USB
  ];

  # Don't compress the initramfs, saves some boot time (also disabled kernel
  # compression suport)
  boot.initrd.compressor = "cat";

  # Don't bother zstd compressing SD card image, takes too long
  sdImage.compressImage = false;
  # Taken from https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/installer/sd-card/sd-image-aarch64.nix#L110
  # Note: Commands below will populate / by placing files in ./files
  sdImage.populateRootCommands = ''
    mkdir -p ./files/boot
    ${config.boot.loader.generic-extlinux-compatible.populateCmd} -c ${config.system.build.toplevel} -d ./files/boot
  '';
  # Based on https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/installer/sd-card/sd-image-aarch64.nix#L79
  # Note: Commands below will populate /boot/firmware by placing files in ./firmware.
  # Note: We use rpi's kernel source which builds all the relevant .dtb firmware
  # files already so we don't need to copy them again like sd-image-aarch64.nix
  # does
  sdImage.populateFirmwareCommands = ''
    # Install proprietary firmware components (raspberrypifw)
    (cd ${pkgs.raspberrypifw}/share/raspberrypi/boot && cp bootcode.bin fixup*.dat start*.elf $NIX_BUILD_TOP/firmware/)

    # Install bootloader (u-boot for aarch64)
    cp ${pkgs.ubootRaspberryPiAarch64}/u-boot.bin firmware/u-boot.bin

    # Add the config
    cp ${./config.txt} firmware/config.txt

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

  services.getty.autologinUser = "slug";

  networking.hostName = "tel-onboard"; # tel-receiver

  # services.avahi = {
  #   enable = true;
  #   nssmdns4 = true;
  #   openFirewall = true;
  #   settings.publish = {
  #     publish-domain = true;
  #     publish-workstation = true;
  #     publish-addresses = true;
  #     disable-publishing = false;
  #   };
  # };

  hardware = {
    enableRedistributableFirmware = lib.mkForce false;

    firmware = [ pkgs.raspberrypiWirelessFirmware ]; # Keep this to make sure wifi works
    firmwareCompression = "none"; # save some boot time hopefully

    # i2c.enable = true;

    # deviceTree = {
    #   enable = true;
    #   filter = "*2837*";
    #
    #   overlays = [
    #     {
    #       name = "enable-i2c";
    #       dtsFile = ./dts/i2c.dts;
    #     }
    #     {
    #       name = "pwm-2chan";
    #       dtsFile = ./dts/pwm.dts;
    #     }
    #     {
    #       name = "spi1-2cs";
    #       dtsFile = ./dts/spi.dts;
    #     }
    #   ];
    # };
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

  # Save space hopefully
  documentation.enable = false;

  environment.defaultPackages = lib.mkForce [ ];
  # buildPlatform defaults to hostPlatform so this fetches from aarch64 cache
  environment.systemPackages = with pkgs; [
    git
    vim
    btop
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

    initrd.availableKernelModules = [
      "xhci_pci"
      "usbhid"
      "usb_storage"
    ];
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

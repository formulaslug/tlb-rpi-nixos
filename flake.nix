{
  description = "NixOS config for FS TLB";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    flake-utils.url = "github:numtide/flake-utils"; # easy system enumeration
    nixos-hardware.url = "github:NixOS/nixos-hardware";
    nixos-hardware.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs = { nixpkgs, flake-utils, ... }@inputs:
    flake-utils.lib.eachDefaultSystem (system:
      let
        # pkgs = import nixpkgs { inherit system; };
        # Used to cross-compile the custom aarch64 kernel
        crossPkgsAarch64 = import nixpkgs {
          localSystem = system;
          crossSystem = "aarch64-linux";
        };
      in
      {
        nixosConfigurations.tlb-pi02w = nixpkgs.lib.nixosSystem {
          specialArgs = { inherit inputs crossPkgsAarch64; };
          modules = [
            # We'll use sd-image.nix instead of sd-image-aarch64.nix, and
            # populate the aarch64 stuff manually (such as config.txt and
            # the rpi firmware). This way we avoid some other included bloat.
            # See ./configuration.nix
            "${nixpkgs}/nixos/modules/installer/sd-card/sd-image.nix"

            {
              # Instead of specifying our native buildPlatform - which requires
              # cross-compiling the entire OS (not just linux) to aarch64 - we
              # can let buildPlatform default to hostPlatform and pretend we
              # are aarch64-linux, which will use the binary cache for
              # everything except the kernel which we'll call with crossPkgs.
              #nixpkgs.buildPlatform = system;
              nixpkgs.hostPlatform = "aarch64-linux";
            }

            ./configuration.nix
          ];
        };
      });
}

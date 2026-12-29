{
  description = "NixOS config for FS TLB";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
  };

  outputs = { nixpkgs, ... }@inputs:
    let
      mkTLBNixosSystem = buildSystem: nixpkgs.lib.nixosSystem {
        specialArgs = {
          inherit inputs;

          # Used to compile the custom aarch64 kernel. On x64 hosts its a
          # cross-compiled package set, on arm64 hosts its native package set
          crossPkgsAarch64 = import nixpkgs {
            localSystem = buildSystem;
            crossSystem = "aarch64-linux";
          };
        };
        modules = [
          # We use sd-image.nix instead of sd-image-aarch64.nix, and
          # populate the aarch64 stuff manually (such as config.txt and
          # the rpi firmware). This way we avoid some other included bloat.
          # See ./configuration.nix
          "${nixpkgs}/nixos/modules/installer/sd-card/sd-image.nix"

          {
            # Instead of specifying our native buildPlatform - which requires
            # cross-compiling the entire OS (not just linux) to aarch64 - we
            # can let buildPlatform default to hostPlatform and pretend we
            # are aarch64-linux, which will use the binary cache for
            # everything except the kernel which we'll call with
            # crossPkgsAarch64.
            nixpkgs.buildPlatform = "aarch64-linux";
            nixpkgs.hostPlatform = "aarch64-linux";
          }

          ./configuration.nix
        ];
      };
    in
    {
      # If you're on an x64 system, build tlb-pi02w-x64-builder.
      # If you're on an arm64 system, build tlb-pi02w-arm64-builder.
      # This way the correct cross compiler is chosen for the kernel.
      nixosConfigurations.tlb-pi02w-x64-builder = mkTLBNixosSystem "x86_64-linux";
      nixosConfigurations.tlb-pi02w-arm64-builder = mkTLBNixosSystem "aarch64-linux";
    };
}

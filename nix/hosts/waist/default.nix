{ inputs, config, ... }:

{
  flake.nixosConfigurations."waist" = inputs.nixpkgs-unstable.lib.nixosSystem {
    system = "aarch64-linux";
    specialArgs = { inherit inputs; };
    modules = [
      inputs.nixos-hardware.nixosModules.raspberry-pi-4
      ./hardware-configuration.nix

      # Core Aspects
      config.flake.modules.nixos.core-common
      config.flake.modules.nixos.hardware-rpi
      config.flake.modules.nixos.virtualisation-docker
      config.flake.modules.nixos.services-ntfy
      config.flake.modules.nixos.services-geoserver

      # Host-specific settings
      (
        { lib, pkgs, ... }:
        {
          networking.hostName = "waist";
          system.stateVersion = "25.11";

          environment.systemPackages = with pkgs; [
            mpv
          ];

          # Disable build-time local checks that trigger platform mismatch on x86 builders
          system.checks = lib.mkForce [ ];
        }
      )
    ];
  };
}

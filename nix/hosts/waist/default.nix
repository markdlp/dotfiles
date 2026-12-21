{ inputs, config, ... }:

{
  flake.nixosConfigurations."waist" = inputs.nixpkgs-unstable.lib.nixosSystem {
    system = "aarch64-linux";
    specialArgs = { inherit inputs; };
    modules = [
      inputs.nixos-hardware.nixosModules.raspberry-pi-4
      inputs.sops-nix.nixosModules.sops
      ./hardware-configuration.nix

      # Core Aspects
      config.flake.modules.nixos.core-common
      config.flake.modules.nixos.hardware-rpi
      config.flake.modules.nixos.services-ntfy
      config.flake.modules.nixos.services-mail-queue
      config.flake.modules.nixos.services-postgresql
      config.flake.modules.nixos.services-openbooks
      config.flake.modules.nixos.services-mealie
      config.flake.modules.nixos.services-stirling-pdf
      config.flake.modules.nixos.services-linkwarden
      config.flake.modules.nixos.services-actual
      config.flake.modules.nixos.services-marimo
      config.flake.modules.nixos.services-futo-notes

      # Host-specific settings
      (
        { lib, pkgs, ... }:
        {
          networking.hostName = "waist";
          system.stateVersion = "25.11";

          sops = {
            defaultSopsFile = ./secrets.yaml;
            age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
          };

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

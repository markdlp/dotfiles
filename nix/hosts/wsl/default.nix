{ inputs, config, ... }:

{
  flake.nixosConfigurations."wsl" = inputs.nixpkgs-unstable.lib.nixosSystem {
    system = "x86_64-linux";
    specialArgs = { inherit inputs; };
    modules = [
      # Core Aspects
      config.flake.modules.nixos.core-common
      config.flake.modules.nixos.core-mail
      config.flake.modules.nixos.wsl
      config.flake.modules.nixos.dev-gnuradio
      config.flake.modules.nixos.dev-omnetpp
      config.flake.modules.nixos.dev-devenv
      config.flake.modules.nixos.dev-python
      config.flake.modules.nixos.dev-java
      config.flake.modules.nixos.dev-antigravity
      config.flake.modules.nixos.dev-c

      # Host-specific settings
      (
        { ... }:
        {
          networking.hostName = "wsl";
          system.stateVersion = "25.11";
        }
      )
    ];
  };
}

{ inputs, config, ... }:

{
  flake.nixosConfigurations."body" = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    specialArgs = { inherit inputs; };
    modules = [
      ./hardware-configuration.nix

      # Core Aspects
      config.flake.modules.nixos.core-common
      config.flake.modules.nixos.core-mail
      config.flake.modules.nixos.desktop-gnome
      config.flake.modules.nixos.desktop-apps
      config.flake.modules.nixos.desktop-audio
      config.flake.modules.nixos.desktop-kitty
      config.flake.modules.nixos.desktop-openspace
      config.flake.modules.nixos.desktop-mbse
      config.flake.modules.nixos.hardware-nvidia
      config.flake.modules.nixos.hardware-storage
      config.flake.modules.nixos.virtualisation-docker
      config.flake.modules.nixos.virtualisation-libvirt
      config.flake.modules.nixos.dev-gnuradio
      config.flake.modules.nixos.dev-omnetpp
      config.flake.modules.nixos.dev-devenv
      config.flake.modules.nixos.dev-python
      config.flake.modules.nixos.dev-antigravity
      config.flake.modules.nixos.dev-c

      # Host-specific settings
      (
        { lib, ... }:
        {
          networking.hostName = "body";
          networking.networkmanager.enable = true;
          systemd.services.NetworkManager-wait-online.enable = false;

          # Local DNS caching & resilient resolution (avoids ISP router DNS drops under concurrent Nix fetches)
          services.resolved = {
            enable = true;
            settings.Resolve = {
              MulticastDNS = false; # Handled by Avahi in core-base
              DNS = [
                "1.1.1.1#one.one.one.one"
                "9.9.9.9#dns.quad9.net"
              ];
              FallbackDNS = [
                "1.0.0.1#one.one.one.one"
                "8.8.8.8#dns.google"
              ];
              DNSOverTLS = "opportunistic";
            };
          };

          # Keep Bluetooth/BLE off by default at boot; enable manually when needed
          hardware.bluetooth.powerOnBoot = false;

          # Bootloader
          boot.loader.systemd-boot.enable = true;
          boot.loader.systemd-boot.configurationLimit = 5;
          boot.loader.efi.canTouchEfiVariables = true;
          boot.loader.timeout = 10;
          boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

          # Whonix KVM & virtual machine definitions
          virtualisation.libvirt.connections."qemu:///system" = {
            networks = [
              {
                definition = inputs.NixVirt.lib.network.writeXML (
                  inputs.NixVirt.lib.network.templates.bridge {
                    name = "default";
                    uuid = "7b8c9d0e-0000-4000-8000-abcdef123456";
                    bridge_name = "virbr0";
                    subnet_byte = 122;
                  }
                );
                active = true;
              }
              {
                definition = ./whonix/Whonix_external_network.xml;
                active = true;
              }
              {
                definition = ./whonix/Whonix_internal_network.xml;
                active = true;
              }
            ];
            pools = [
              {
                definition = inputs.NixVirt.lib.pool.writeXML {
                  type = "dir";
                  name = "default";
                  uuid = "a1e7f92c-f9ad-43ee-bfbd-459629ce9471";
                  target.path = "/var/lib/libvirt/images";
                };
                active = true;
              }
            ];
            domains = [
              {
                definition = ./whonix/Whonix-Gateway.xml;
                active = false;
              }
              {
                definition = ./whonix/Whonix-Workstation.xml;
                active = false;
              }
              {
                definition = inputs.NixVirt.lib.domain.writeXML (
                  lib.recursiveUpdate
                    (inputs.NixVirt.lib.domain.templates.linux {
                      name = "marksHat";
                      uuid = "e5f6a7b8-5555-4eee-cccc-abcdef123456";
                      memory = {
                        count = 4;
                        unit = "GiB";
                      };
                      bridge_name = "virbr0";
                      storage_vol = /var/lib/libvirt/images/marksHat.qcow2;
                    })
                    {
                      # Shared memfd memory backing required by VirtioFS
                      memoryBacking = {
                        source.type = "memfd";
                        access.mode = "shared";
                      };
                      devices = {
                        # Pin SPICE OpenGL to the AMD iGPU (PCI:7:0:0) so libvirt doesn't
                        # auto-pick the discrete NVIDIA render node (blocked by cgroup ACLs
                        # and kept in D3cold by PRIME offload finegrained power management).
                        graphics.gl.rendernode = "/dev/dri/by-path/pci-0000:07:00.0-render";
                        # Isolated VirtioFS shares for Kali (RW exchange + RO tools/wordlists)
                        filesystem = [
                          {
                            type = "mount";
                            accessmode = "passthrough";
                            driver.type = "virtiofs";
                            source.dir = "/home/mark/Workspaces/kali-share";
                            target.dir = "kali-share";
                          }
                          {
                            type = "mount";
                            accessmode = "passthrough";
                            driver.type = "virtiofs";
                            source.dir = "/home/mark/Workspaces/kali-tools";
                            target.dir = "kali-tools";
                            readonly = { };
                          }
                        ];
                      };
                    }
                );
                active = false;
              }
            ];
          };

          system.stateVersion = "25.11";
        }
      )
    ];
  };
}

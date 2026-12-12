{ inputs, ... }:

{
  flake.modules.nixos.virtualisation-libvirt =
    { pkgs, ... }:
    {
      imports = [
        inputs.NixVirt.nixosModules.default
      ];

      # Enable dconf (required for virt-manager to persist configuration)
      programs.dconf.enable = true;

      # Enable libvirt (QEMU/KVM), unprivileged QEMU, VirtioFS, and software TPM
      virtualisation.libvirt.enable = true;
      virtualisation.libvirt.swtpm.enable = true;
      virtualisation.libvirtd = {
        onBoot = "ignore";
        onShutdown = "shutdown";
        qemu = {
          package = pkgs.qemu_kvm;
          runAsRoot = false;
          vhostUserPackages = [ pkgs.virtiofsd ];
        };
      };

      # Enable dynamic USB passthrough (Wi-Fi adapters, SDR dongles, tokens) via SPICE
      virtualisation.spiceUSBRedirection.enable = true;
      programs.virt-manager.enable = true;

      # Declaratively provision isolated host directories for Kali VirtioFS shares
      systemd.tmpfiles.rules = [
        "d /home/mark/Workspaces 0755 mark users -"
        "d /home/mark/Workspaces/kali-share 0750 mark users -"
        "d /home/mark/Workspaces/kali-tools 0750 mark users -"
      ];

      # Ensure dnsmasq is available for virtual network DHCP/DNS
      environment.systemPackages = [
        pkgs.dnsmasq
      ];

      # Add user mark to virtualization groups
      users.users.mark.extraGroups = [
        "libvirtd"
        "kvm"
      ];

      # Zsh virtualization lifecycle helpers (scoped to hosts importing this aspect)
      programs.zsh = {
        shellAliases = {
          vm-list = "virsh -c qemu:///system list --all";
          kali-up = "virsh -c qemu:///system start marksHat";
          kali-down = "virsh -c qemu:///system shutdown marksHat";
        };

        interactiveShellInit = ''
          function whonix-up() {
            local uri="qemu:///system"
            if [[ "$(virsh -c "$uri" domstate Whonix-Gateway 2>/dev/null)" != "running" ]]; then
              virsh -c "$uri" start Whonix-Gateway || return $?
            fi
            if [[ "$(virsh -c "$uri" domstate Whonix-Workstation 2>/dev/null)" != "running" ]]; then
              virsh -c "$uri" start Whonix-Workstation || return $?
            fi
          }

          function whonix-down() {
            local uri="qemu:///system"
            if [[ "$(virsh -c "$uri" domstate Whonix-Workstation 2>/dev/null)" == "running" ]]; then
              virsh -c "$uri" shutdown Whonix-Workstation
            fi
            if [[ "$(virsh -c "$uri" domstate Whonix-Gateway 2>/dev/null)" == "running" ]]; then
              virsh -c "$uri" shutdown Whonix-Gateway
            fi
          }
        '';
      };
    };
}

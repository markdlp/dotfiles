# Workstation Sandboxes, Virtualisation & Custom Packages

This document covers the isolated engineering environments, virtual machine infrastructure, GPU offload setup, and custom derivations configured primarily for the **`body`** workstation.

---

## 1. Bubblewrap-Sandboxed MBSE Suite ([`aspects/desktop/mbse.nix`](../aspects/desktop/mbse.nix))

Eclipse Capella and SCRAM run inside hardened **Bubblewrap (`bwrap`)** user-namespace sandboxes so Eclipse workspaces, plugins, and Java state cannot read or clutter your real `$HOME` directory or access the network unless explicitly permitted.

### Sandbox Filesystem & Namespace Isolation

- **Isolated `$HOME`**: Bound to `~/Workspaces/mbse/.sandbox-home` (hiding `~/.ssh`, `~/.gnupg`, browser profiles, and dotfiles).
- **Shared Modeling Projects**: Bound read-write at `~/Workspaces/mbse/projects` (and set as default `-data` workspace).
- **Namespace Unsharing**: Unshares PID (`--unshare-pid`), UTS (`--unshare-uts`), and network (`--unshare-net` by default), with `--die-with-parent` cleanup and GPU/X11/Wayland socket pass-through.

### Available MBSE Commands

| Command | Network | Description |
| :--- | :---: | :--- |
| `capella` | **Offline** (`--unshare-net`) | Launches Eclipse Capella 7.1.0 air-gapped against `~/Workspaces/mbse/projects` (also exposed as the GNOME desktop launcher). |
| `capella-online` | **Enabled** | Launches Capella with read-only DNS/TLS `/etc/resolv.conf` & `/etc/ssl` bindings for installing update-site add-ons (e.g. Filtering, Requirements, Python4Capella). |
| `scram [args...]` | **Offline** (`--unshare-net`) | Runs the SCRAM 0.16.2 Open-PSA fault-tree / event-tree Probabilistic Risk Analysis CLI inside `~/Workspaces/mbse/projects`. |
| `mbse-shell` | **Offline** (`--unshare-net`) | Opens an interactive Bash shell inside the sandbox with `capella`, `scram`, `graphviz` (`dot`), and `git` on `$PATH`. |

---

## 2. Declarative KVM / Libvirt & Whonix ([`aspects/virtualisation/libvirt.nix`](../aspects/virtualisation/libvirt.nix) & [`hosts/body/default.nix`](../hosts/body/default.nix))

`body` uses **NixVirt** alongside unprivileged QEMU/KVM (`runAsRoot = false`), `virtiofsd`, `swtpm` (TPM 2.0 emulation), SPICE USB redirection, `dnsmasq`, and `virt-manager` to manage virtual networks, storage pools, and domains declaratively under `qemu:///system`, with graceful ACPI VM shutdowns on host poweroff (`onShutdown = "shutdown"`).

### Declarative Networks, Storage Pools & Domains

| Resource | Type | Boot State | Details |
| :--- | :--- | :---: | :--- |
| `default` | Libvirt Network | Active | NAT bridge `virbr0` (`192.168.122.0/24`, DHCP + DNS) dedicated to non-Whonix VMs (`marksHat`) |
| `Whonix-External` | Libvirt Network | Active | NAT bridge `virbr1` (`10.0.2.2/24`, no host DNS/DHCP) dedicated to `Whonix-Gateway` ([`Whonix_external_network.xml`](../hosts/body/whonix/Whonix_external_network.xml)) |
| `Whonix-Internal` | Libvirt Network | Active | Isolated Tor-routed internal bridge `virbr2` ([`Whonix_internal_network.xml`](../hosts/body/whonix/Whonix_internal_network.xml)) |
| `default` | Storage Pool | Active | Directory pool backed by `/var/lib/libvirt/images` |
| `Whonix-Gateway` | VM Domain | Inactive | Tor gateway appliance (1 vCPU, 2 GB RAM, no virtual audio, `discard='unmap'`, [`Whonix-Gateway.xml`](../hosts/body/whonix/Whonix-Gateway.xml)) |
| `Whonix-Workstation` | VM Domain | Inactive | Isolated Tor workstation (2 vCPUs, 4 GB RAM, output-only audio, `discard='unmap'`, [`Whonix-Workstation.xml`](../hosts/body/whonix/Whonix-Workstation.xml)) |
| `marksHat` | VM Domain | Inactive | Kali Linux VM (4 vCPUs, 4 GiB RAM, `virbr0`, AMD iGPU SPICE GL `pci-0000:07:00.0`, VirtioFS `kali-share` RW & `kali-tools` RO) |

### Kali VirtioFS Shares & Guest Ergonomics (`marksHat`)

Host directories are provisioned by `systemd.tmpfiles.rules` outside `$HOME` root (completely isolated from Whonix):

- **`~/Workspaces/kali-share`** → mount tag `kali-share` (read-write exchange)
- **`~/Workspaces/kali-tools`** → mount tag `kali-tools` (read-only tools & wordlists)

Inside the Kali guest, enable lazy automounts in `/etc/fstab` and SPICE/QEMU guest agents:

```bash
sudo mkdir -p /mnt/share /mnt/tools
sudo tee -a /etc/fstab <<'EOF'
kali-share  /mnt/share  virtiofs  defaults,nofail,x-systemd.automount  0  0
kali-tools  /mnt/tools  virtiofs  ro,defaults,nofail,x-systemd.automount  0  0
EOF
sudo systemctl daemon-reload && sudo mount -a
sudo apt update && sudo apt install -y spice-vdagent qemu-guest-agent
```

### Common VM Operations & Zsh Helpers

Defined in [`aspects/virtualisation/libvirt.nix`](../aspects/virtualisation/libvirt.nix):

```zsh
# List all defined VMs and their states
vm-list

# Start / gracefully shut down Whonix (Gateway -> Workstation / reverse)
whonix-up
whonix-down

# Start / gracefully shut down Kali (marksHat)
kali-up
kali-down

# Launch GUI console manager (supports SPICE USB passthrough)
virt-manager
```

---

## 3. Hybrid NVIDIA PRIME Offload & Container GPU Access

### NVIDIA PRIME Render Offload ([`aspects/hardware/nvidia.nix`](../aspects/hardware/nvidia.nix))

`body` runs hybrid graphics with the AMD iGPU (`PCI:7:0:0`) driving the desktop session for low idle power (`powerManagement.finegrained = true`) and the discrete NVIDIA GPU (`PCI:1:0:0`) available on demand:

```zsh
# Run a heavy 3D / CUDA / OpenGL application on the discrete NVIDIA GPU
nvidia-offload openspace
nvidia-offload blender
nvidia-offload godot4
```

### Docker + NVIDIA CDI ([`aspects/virtualisation/docker.nix`](../aspects/virtualisation/docker.nix))

`virtualisation.docker` enables Container Device Interface (`daemon.settings.features.cdi = true`) and automatically activates `hardware.nvidia-container-toolkit` on hosts where the `nvidia` video driver is enabled (`body`), while staying lightweight on `waist`:

```zsh
# Run a GPU-accelerated container on body via CDI
docker run --rm --device nvidia.com/gpu=all ubuntu nvidia-smi
```

---

## 4. Custom Packaged Software ([`nix/pkgs/`](../pkgs/))

Packages unavailable or outdated in upstream `nixpkgs` are maintained locally under [`nix/pkgs/`](../pkgs/):

| Package | Version | Source | Packaging Notes |
| :--- | :--- | :--- | :--- |
| **`capella`** | `7.1.0` | [`pkgs/capella/package.nix`](../pkgs/capella/package.nix) | `autoPatchelfHook` + `webkitgtk_4_1` SWT runtime; prunes non-Linux JNA binaries; consumed by `desktop-mbse`. |
| **`handy`** | `0.10.1` | [`pkgs/handy/package.nix`](../pkgs/handy/package.nix) | Offline speech-to-text desktop app wrapped via `appimageTools.wrapType2` with tray & `xdotool` support. |
| **`omnetpp`** | `6.5.0` | [`pkgs/omnetpp/package.nix`](../pkgs/omnetpp/package.nix) | Compiled in-place (`OMNETPP_ROOT`) with Clang, Qt6 Qtenv + OpenSceneGraph 3D, OpenMPI (`WITH_PARSIM=yes`), Python Scave stack, and `autoPatchelfHook`-wrapped Eclipse IDE (`~/.local/state/omnetpp`, default workspace `~/Workspaces/omnetpp`); consumed by `dev-omnetpp` on `body` and `wsl`. |
| **`openrocket`** | `24.12` | [`pkgs/openrocket/package.nix`](../pkgs/openrocket/package.nix) | Wraps upstream JAR on `jre` with required `--add-exports` / `--add-opens` Java Swing/AWT flags and extracted hicolor icons. |
| **`openspace`** | `0.21.2-1` | [`pkgs/openspace/package.nix`](../pkgs/openspace/package.nix) | Astronomy visualization AppImage stripped of conflicting bundled `libstdc++`/`libgcc_s` and launched via [`openspace-wrapper.sh`](../pkgs/openspace/openspace-wrapper.sh). |
| **`scram`** | `0.16.2` | [`pkgs/scram/package.nix`](../pkgs/scram/package.nix) | Open-PSA Probabilistic Risk Analysis C++ CLI patched for Boost 1.89 (`Boost::system` removal, `filesystem::copy_options`) and GCC 14+ `<cstdint>`. |
| **`twine`** | `2.12.1` | [`pkgs/twine/package.nix`](../pkgs/twine/package.nix) | Interactive fiction editor wrapped with `autoPatchelfHook` and automatic Wayland Ozone hint (`--ozone-platform-hint=auto`). |

---

## 5. Declarative Desktop Hooks ([`aspects/desktop/apps.nix`](../aspects/desktop/apps.nix))

- **Flathub Numerical Computing (`flatpak-repo-flathub.service`)**: System oneshot unit that registers Flathub and non-interactively installs **Nelson** (`io.github.nelson_lang.Nelson`) and **Scilab** (`org.scilab.Scilab`), paired with CLI shim binaries `nelson` and `scilab` on `$PATH`.
- **Zotero Better BibTeX Auto-Updater (`zotero-better-bibtex.service`)**: User systemd oneshot service that downloads the latest `zotero-better-bibtex.xpi` into `~/.local/share/zotero-extensions/` (refreshing if older than 14 days) and symlinks it into every `~/.zotero/zotero/*/extensions/` profile.
- **JetBrains Toolbox & `nix-ld`**: `programs.nix-ld.libraries` provides a complete X11/Wayland/GTK/OpenGL library set so unpatched JetBrains IDEs installed via `jetbrains-toolbox` (`~/.local/share/JetBrains/Toolbox/scripts`) run natively on NixOS.

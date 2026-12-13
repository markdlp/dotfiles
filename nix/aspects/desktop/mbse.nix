{ ... }:

{
  flake.modules.nixos.desktop-mbse =
    { pkgs, ... }:
    let
      capellaPkg = pkgs.callPackage ../../pkgs/capella/package.nix { };
      modelioPkg = pkgs.callPackage ../../pkgs/modelio/package.nix { };
      scramPkg = pkgs.callPackage ../../pkgs/scram/package.nix { };

      workspaceExpr = "$HOME/Workspaces/mbse";

      mkSandbox =
        { name
        , allowNetwork ? false
        , execCmd
        }:
        pkgs.writeShellScriptBin name ''
          set -euo pipefail

          WORKSPACE="${workspaceExpr}"
          SANDBOX_HOME="$WORKSPACE/.sandbox-home"
          PROJECTS_DIR="$WORKSPACE/projects"

          mkdir -p "$SANDBOX_HOME/.config" "$SANDBOX_HOME/.local/share" "$PROJECTS_DIR/modelio"

          BWRAP_ARGS=(
            --die-with-parent
            --new-session
            --unshare-pid
            --unshare-uts
            ${if allowNetwork then "" else "--unshare-net"}
            --ro-bind /nix/store /nix/store
            --ro-bind /etc/fonts /etc/fonts
            --ro-bind-try /etc/static/fonts /etc/static/fonts
            --ro-bind-try /etc/localtime /etc/localtime
            --ro-bind-try /etc/passwd /etc/passwd
            --ro-bind-try /etc/group /etc/group
            --dev /dev
            --dev-bind-try /dev/dri /dev/dri
            --proc /proc
            --tmpfs /tmp
            --tmpfs /run
            --dir "/run/user/$(id -u)"
            --bind "$SANDBOX_HOME" "$HOME"
            --bind "$PROJECTS_DIR" "$PROJECTS_DIR"
            --chdir "$PROJECTS_DIR"
            --setenv HOME "$HOME"
            --setenv XDG_RUNTIME_DIR "/run/user/$(id -u)"
            --setenv XDG_CONFIG_HOME "$HOME/.config"
            --setenv XDG_DATA_HOME "$HOME/.local/share"
            --setenv XDG_CACHE_HOME "$HOME/.cache"
            --setenv GDK_BACKEND "x11"
            --setenv WEBKIT_DISABLE_DMABUF_RENDERER "1"
            --setenv PATH "${pkgs.lib.makeBinPath [ capellaPkg modelioPkg scramPkg pkgs.graphviz pkgs.git pkgs.coreutils pkgs.bashInteractive ]}"
          )

          ${if allowNetwork then ''
          BWRAP_ARGS+=(
            --ro-bind-try /etc/hosts /etc/hosts
            --ro-bind-try /etc/resolv.conf /etc/resolv.conf
            --ro-bind-try /etc/ssl /etc/ssl
            --ro-bind-try /etc/static/ssl /etc/static/ssl
            --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf
          )
          '' else ""}

          if [ -n "''${DISPLAY:-}" ] && [ -d /tmp/.X11-unix ]; then
            BWRAP_ARGS+=( --ro-bind /tmp/.X11-unix /tmp/.X11-unix --setenv DISPLAY "$DISPLAY" )
            if [ -n "''${XAUTHORITY:-}" ] && [ -f "$XAUTHORITY" ]; then
              BWRAP_ARGS+=( --ro-bind "$XAUTHORITY" "/run/user/$(id -u)/.Xauthority" --setenv XAUTHORITY "/run/user/$(id -u)/.Xauthority" )
            fi
          fi

          if [ -n "''${WAYLAND_DISPLAY:-}" ] && [ -S "/run/user/$(id -u)/$WAYLAND_DISPLAY" ]; then
            BWRAP_ARGS+=(
              --ro-bind "/run/user/$(id -u)/$WAYLAND_DISPLAY" "/run/user/$(id -u)/$WAYLAND_DISPLAY"
              --setenv WAYLAND_DISPLAY "$WAYLAND_DISPLAY"
              --setenv XDG_RUNTIME_DIR "/run/user/$(id -u)"
            )
          fi

          exec ${pkgs.bubblewrap}/bin/bwrap "''${BWRAP_ARGS[@]}" ${execCmd}
        '';

      capellaOffline = mkSandbox {
        name = "capella";
        allowNetwork = false;
        execCmd = ''${capellaPkg}/bin/capella -data "$PROJECTS_DIR" "$@"'';
      };

      capellaOnline = mkSandbox {
        name = "capella-online";
        allowNetwork = true;
        execCmd = ''${capellaPkg}/bin/capella -data "$PROJECTS_DIR" "$@"'';
      };

      modelioOffline = mkSandbox {
        name = "modelio";
        allowNetwork = false;
        execCmd = ''${modelioPkg}/bin/modelio -workspace "$PROJECTS_DIR/modelio" "$@"'';
      };

      modelioOnline = mkSandbox {
        name = "modelio-online";
        allowNetwork = true;
        execCmd = ''${modelioPkg}/bin/modelio -workspace "$PROJECTS_DIR/modelio" "$@"'';
      };

      scramSandboxed = mkSandbox {
        name = "scram";
        allowNetwork = false;
        execCmd = ''${scramPkg}/bin/scram "$@"'';
      };

      mbseShell = mkSandbox {
        name = "mbse-shell";
        allowNetwork = false;
        execCmd = ''${pkgs.bashInteractive}/bin/bash "$@"'';
      };

      capellaDesktop = pkgs.makeDesktopItem {
        name = "capella";
        exec = "capella";
        icon = "${capellaPkg}/share/pixmaps/capella.xpm";
        comment = "Eclipse Capella MBSE (Sandboxed & Offline)";
        desktopName = "Eclipse Capella (Sandboxed)";
        genericName = "MBSE Modeling Tool";
        categories = [ "Development" "Engineering" ];
        terminal = false;
      };

      modelioDesktop = pkgs.makeDesktopItem {
        name = "modelio";
        exec = "modelio";
        icon = "modelio";
        comment = "Modelio UML/BPMN/SysML (Sandboxed & Offline)";
        desktopName = "Modelio (Sandboxed)";
        genericName = "Modeling Environment";
        categories = [ "Development" "Engineering" ];
        terminal = false;
      };
    in
    {
      environment.systemPackages = [
        capellaOffline
        capellaOnline
        modelioOffline
        modelioOnline
        scramSandboxed
        mbseShell
        capellaDesktop
        modelioDesktop
      ];
    };
}

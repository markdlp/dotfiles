{ ... }:

{
  flake.modules.nixos.dev-omnetpp =
    { pkgs, ... }:
    let
      omnetppPkg = pkgs.callPackage ../../pkgs/omnetpp/package.nix { };

      omnetppSamples = pkgs.writeShellScriptBin "omnetpp-samples" ''
        set -euo pipefail

        SAMPLES_SRC="${omnetppPkg}/opt/omnetpp/samples"
        DEFAULT_DEST="''${OMNETPP_WORKSPACE:-$HOME/Workspaces/omnetpp}/samples"

        usage() {
          cat <<'EOF'
        Usage:
          omnetpp-samples [list]                 List bundled OMNeT++ sample projects
          omnetpp-samples copy <name> [dest]     Copy a writable sample into ~/Workspaces/omnetpp/samples/<name>
          omnetpp-samples copy --all [dest]      Copy all bundled samples into ~/Workspaces/omnetpp/samples/
          omnetpp-samples path                   Print the read-only /nix/store samples path
        EOF
        }

        cmd="''${1:-list}"
        case "$cmd" in
          list)
            echo "Bundled OMNeT++ ${omnetppPkg.version} samples ($SAMPLES_SRC):"
            for dir in "$SAMPLES_SRC"/*; do
              [ -d "$dir" ] && printf '  - %s\n' "$(basename "$dir")"
            done
            ;;
          path)
            echo "$SAMPLES_SRC"
            ;;
          copy)
            target="''${2:-}"
            dest_root="''${3:-$DEFAULT_DEST}"
            if [ -z "$target" ]; then
              usage >&2
              exit 1
            fi
            mkdir -p "$dest_root"
            if [ "$target" = "--all" ]; then
              for dir in "$SAMPLES_SRC"/*; do
                [ -d "$dir" ] || continue
                name="$(basename "$dir")"
                out_dir="$dest_root/$name"
                if [ -e "$out_dir" ]; then
                  echo "Skipping existing $out_dir"
                else
                  cp -R "$dir" "$out_dir"
                  chmod -R u+rwX "$out_dir"
                  echo "Copied $name -> $out_dir"
                fi
              done
            else
              src_dir="$SAMPLES_SRC/$target"
              if [ ! -d "$src_dir" ]; then
                echo "Error: unknown sample '$target'. Run 'omnetpp-samples list' to see available samples." >&2
                exit 1
              fi
              out_dir="$dest_root/$target"
              if [ -e "$out_dir" ]; then
                echo "Error: destination '$out_dir' already exists." >&2
                exit 1
              fi
              cp -R "$src_dir" "$out_dir"
              chmod -R u+rwX "$out_dir"
              echo "Copied writable sample '$target' -> $out_dir"
              echo "Next: cd \"$out_dir\" && opp_makemake -f --deep && make"
            fi
            ;;
          -h|--help|help)
            usage
            ;;
          *)
            echo "Unknown subcommand: $cmd" >&2
            usage >&2
            exit 1
            ;;
        esac
      '';

      omnetppDesktop = pkgs.makeDesktopItem {
        name = "omnetpp";
        desktopName = "OMNeT++ IDE";
        genericName = "Discrete Event Network Simulator";
        comment = "OMNeT++ 6.5.0 Simulation Environment (Qtenv 3D & OpenMPI)";
        exec = "omnetpp %F";
        icon = "omnetpp";
        categories = [
          "Development"
          "IDE"
          "Engineering"
          "Science"
        ];
        startupWMClass = "OMNeT++";
      };
    in
    {
      # Enable dconf service and D-Bus integration required by GTK3 / Eclipse SWT
      programs.dconf.enable = true;

      environment.sessionVariables = {
        OMNETPP_ROOT = "${omnetppPkg}/opt/omnetpp";
        __omnetpp_root_dir = "${omnetppPkg}/opt/omnetpp";
        OMNETPP_RELEASE = "omnetpp-${omnetppPkg.version}";
        OMNETPP_IMAGE_PATH = "${omnetppPkg}/opt/omnetpp/images";
      };

      environment.systemPackages = [
        omnetppPkg
        omnetppSamples
        omnetppDesktop
        pkgs.clangStdenv.cc
        pkgs.openmpi
        pkgs.lldb
      ];
    };
}

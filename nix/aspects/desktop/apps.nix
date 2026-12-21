{ inputs, ... }:

{
  flake.modules.nixos.desktop-apps =
    { pkgs, ... }:
    let
      pkgsUnstable = import inputs.nixpkgs-unstable {
        inherit (pkgs.stdenv.hostPlatform) system;
        config = {
          allowUnfree = true;
          # Zotero requires Firefox ESR 140 runtime; use Mozilla's prebuilt binary via
          # nixpkgs-unstable instead of compiling broken source ESR 140 on nixos-26.05.
          permittedInsecurePackages = [
            "firefox-esr-140-bin-unwrapped-140.17.0esr"
          ];
        };
      };
      openrocket = pkgs.callPackage ../../pkgs/openrocket/package.nix { };
      handy = pkgs.callPackage ../../pkgs/handy/package.nix { };
      futo-notes = pkgs.callPackage ../../pkgs/futo-notes/package.nix { };
      twine = pkgs.callPackage ../../pkgs/twine/package.nix { };
      vosviewer = pkgs.callPackage ../../pkgs/vosviewer/package.nix { };
      weka = pkgs.callPackage ../../pkgs/weka/package.nix { };

      # Mirrors windows/AppData/Roaming/Element/config.json; update both when moving off matrix.org
      elementConfig = builtins.toJSON {
        default_server_config = {
          "m.homeserver" = {
            base_url = "https://matrix-client.matrix.org";
            server_name = "matrix.org";
          };
        };
        disable_custom_urls = true;
        disable_guests = true;
        default_theme = "dark";
        setting_defaults = {
          use_system_theme = true;
          "UIFeature.identityServer" = false;
          "UIFeature.urlPreviews" = false;
        };
      };
    in
    {
      # --- FIREFOX WITH PWA SUPPORT ---
      programs.firefox = {
        enable = true;
        package = pkgs.firefox;
        nativeMessagingHosts.packages = [ pkgs.firefoxpwa ];
      };

      environment.localBinInPath = true;

      # --- JETBRAINS TOOLBOX & NATIVE IDE RUNTIME ---
      environment.extraInit = ''
        if [ -d "$HOME/.local/share/JetBrains/Toolbox/scripts" ]; then
          export PATH="$HOME/.local/share/JetBrains/Toolbox/scripts:$PATH"
        fi
      '';

      environment.sessionVariables.NIXOS_OZONE_WL = "1";

      programs.nix-ld.libraries = with pkgs; [
        stdenv.cc.cc.lib
        zlib
        glib
        nss
        nspr
        alsa-lib
        cups
        dbus
        expat
        fontconfig
        freetype
        libGL
        libxkbcommon
        at-spi2-atk
        at-spi2-core
        cairo
        gdk-pixbuf
        gtk3
        pango
        libdrm
        mesa
        wayland
        libX11
        libXcomposite
        libXdamage
        libXext
        libXfixes
        libXrandr
        libxcb
        libXtst
        libXi
        libXrender
        openssl
        curl
      ];

      # --- FLATPAK SUPPORT (NELSON & SCILAB NUMERICAL SOFTWARE) ---
      services.flatpak.enable = true;

      systemd.services.flatpak-repo-flathub = {
        description = "Configure Flathub repository and install Nelson & Scilab";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = with pkgs; [ flatpak coreutils gnugrep curl ];
        script = ''
          needs_flathub=0
          needs_nelson=0
          needs_scilab=0

          flatpak remotes --system --columns=name | grep -qx 'flathub' || needs_flathub=1
          flatpak info --system io.github.nelson_lang.Nelson >/dev/null 2>&1 || needs_nelson=1
          flatpak info --system org.scilab.Scilab >/dev/null 2>&1 || needs_scilab=1

          if [ "$needs_flathub" -eq 0 ] && [ "$needs_nelson" -eq 0 ] && [ "$needs_scilab" -eq 0 ]; then
            exit 0
          fi

          # NetworkManager-wait-online is disabled, so wait briefly for Flathub reachability
          for _ in $(seq 1 10); do
            if curl -fsSI --max-time 2 https://dl.flathub.org/repo/flathub.flatpakrepo >/dev/null 2>&1; then
              break
            fi
            sleep 2
          done

          if [ "$needs_flathub" -eq 1 ]; then
            flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
          fi
          if [ "$needs_nelson" -eq 1 ]; then
            flatpak install -y --noninteractive flathub io.github.nelson_lang.Nelson || true
          fi
          if [ "$needs_scilab" -eq 1 ]; then
            flatpak install -y --noninteractive flathub org.scilab.Scilab || true
          fi
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      # --- ZOTERO BETTER BIBTEX EXTENSION HOOK ---
      systemd.user.services.zotero-better-bibtex = {
        description = "Fetch and install latest Zotero Better BibTeX extension";
        wantedBy = [ "default.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = with pkgs; [ curl coreutils findutils ];
        script = ''
          EXT_DIR="$HOME/.local/share/zotero-extensions"
          mkdir -p "$EXT_DIR"
          XPI_TARGET="$EXT_DIR/zotero-better-bibtex@iris-advies.com.xpi"

          if [ ! -f "$XPI_TARGET" ] || [ $(find "$XPI_TARGET" -mtime +14) ]; then
            curl -sSL "https://github.com/retorquere/zotero-better-bibtex/releases/latest/download/zotero-better-bibtex.xpi" -o "$XPI_TARGET.tmp" && \
            mv "$XPI_TARGET.tmp" "$XPI_TARGET"
          fi

          for p in $HOME/.zotero/zotero/*; do
            if [ -d "$p" ]; then
              mkdir -p "$p/extensions"
              ln -sf "$XPI_TARGET" "$p/extensions/zotero-better-bibtex@iris-advies.com.xpi"
            fi
          done
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      # --- ELEMENT (MATRIX) DECLARATIVE CONFIG ---
      environment.etc."xdg/Element/config.json".text = elementConfig;

      systemd.user.tmpfiles.rules = [
        "d %h/.config/Element 0755 - - -"
        "L+ %h/.config/Element/config.json - - - - /etc/xdg/Element/config.json"
      ];

      # --- GUI & DESKTOP APPLICATIONS ---
      environment.systemPackages = with pkgs; [
        # Editors
        vscode
        neovim

        # Web, Internet & Communications
        firefoxpwa
  
        (thunderbird.override {
          extraPolicies = {
            ExtensionSettings = {
              "sendlater3@kamens.us" = {
                # "normal_installed" lets you disable/remove it in UI; "force_installed" locks it on
                installation_mode = "normal_installed";
                install_url = "https://addons.thunderbird.net/thunderbird/downloads/latest/send-later-3/addon-send_later_3-latest.xpi";
              };
            };
          };
        })

        transmission_4-gtk
        signal-desktop
        jami
        pidgin
        element-desktop

        # Productivity, Office & Knowledge
        obsidian
        appflowy
        futo-notes
        localsend
        pkgsUnstable.zotero
        libreoffice-qt
        texliveFull
        hunspell
        hunspellDicts.el-gr
        hunspellDicts.en-gb-large

        # Science, GIS & Engineering
        freecad
        kicad
        openrocket
        vosviewer
        weka
        qgis-ltr
        josm
        minizinc
        minizinc-ide
        gecode
        chuffed
        praat
        logisim-evolution
        jflap
        workcraft
        graphviz
        xdot
        tikzit
        stellarium
        sweethome3d.application
        elan
        (pkgs.writeShellScriptBin "nelson" ''
          exec flatpak run io.github.nelson_lang.Nelson "$@"
        '')
        (pkgs.writeShellScriptBin "scilab" ''
          exec flatpak run org.scilab.Scilab "$@"
        '')

        # Creative, Media, Optimization & Simulation
        (wrapOBS {
          plugins = with obs-studio-plugins; [
            obs-vkcapture
            obs-pipewire-audio-capture
          ];
        })
        darktable
        handbrake
        curtail
        oxipng
        jpegoptim
        pdfcpu
        exiftool
        helio-workstation
        musescore
        audacity
        ffmpeg
        mpv
        deadbeef
        spotify
        vlc
        stremio-linux-shell
        flightgear

        # Security & Password Management
        bitwarden-desktop

        # Utility & Development Tools
        handy
        bruno
        caligula
        rpi-imager
        angryipscanner
        ciscoPacketTracer9
        godot_4
        twine
        (prismlauncher.override {
          jdks = [
            temurin-bin-21
            temurin-bin-25
          ];
        })
        jetbrains-toolbox
      ];
    }
  ;
}

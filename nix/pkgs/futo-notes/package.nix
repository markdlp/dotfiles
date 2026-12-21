{
  lib,
  appimageTools,
  fetchurl,
}:

let
  pname = "futo-notes";
  version = "2.0.8";

  src = fetchurl {
    url = "https://gitlab.futo.org/api/v4/projects/488/packages/generic/futo-notes/v${version}/FUTO-Notes-${version}-x86_64.AppImage";
    hash = "sha256-Jzs1Svgdr7olH72bwe0rA17kjw9dzBB3DY5kATf0YOg=";
  };

  appimageContents = appimageTools.extractType2 {
    inherit pname version src;
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  extraPkgs =
    pkgs: with pkgs; [
      webkitgtk_4_1
      glib
      gtk3
      cairo
      pango
      gdk-pixbuf
      libsoup_3
      openssl
      librsvg
      libayatana-appindicator
      gst_all_1.gstreamer
      gst_all_1.gst-plugins-base
    ];

  extraInstallCommands = ''
    desktop_file="$(find ${appimageContents} -maxdepth 1 -name '*.desktop' -print -quit)"
    if [ -z "$desktop_file" ] && [ -d "${appimageContents}/usr/share/applications" ]; then
      desktop_file="$(find ${appimageContents}/usr/share/applications -maxdepth 1 -name '*.desktop' -print -quit)"
    fi

    if [ -n "$desktop_file" ]; then
      install -m 444 -D "$desktop_file" "$out/share/applications/futo-notes.desktop"
      sed -i 's|^Exec=.*|Exec=futo-notes %U|' "$out/share/applications/futo-notes.desktop"
    fi

    found_icon=0
    for icon in ${appimageContents}/usr/share/icons/hicolor/*/apps/*; do
      if [ -f "$icon" ]; then
        rel="''${icon#${appimageContents}/usr/share/icons/}"
        install -m 444 -D "$icon" "$out/share/icons/$rel"
        found_icon=1
      fi
    done

    if [ "$found_icon" -eq 0 ]; then
      for icon in ${appimageContents}/*.png ${appimageContents}/.DirIcon; do
        if [ -f "$icon" ]; then
          install -m 444 -D "$icon" "$out/share/icons/hicolor/256x256/apps/futo-notes.png"
          break
        fi
      done
    fi
  '';

  meta = {
    description = "Offline-first Markdown notes app with optional E2EE self-hosted sync";
    homepage = "https://notes.futo.tech";
    # FUTO Source First License 1.1 (core-base enables nixpkgs.config.allowUnfree)
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "futo-notes";
  };
}

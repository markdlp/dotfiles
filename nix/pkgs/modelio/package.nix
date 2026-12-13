{ lib
, stdenv
, fetchurl
, autoPatchelfHook
, makeWrapper
, temurin-bin-21
, alsa-lib
, at-spi2-atk
, at-spi2-core
, cairo
, cups
, dbus
, expat
, fontconfig
, freetype
, gdk-pixbuf
, glib
, gtk3
, libdrm
, libgbm
, libGL
, libX11
, libXScrnSaver
, libXcomposite
, libXcursor
, libXdamage
, libXext
, libXfixes
, libXi
, libXrandr
, libXrender
, libXtst
, libxcb
, libxkbcommon
, nspr
, nss
, pango
, wayland
, webkitgtk_4_1
, zlib
}:

let
  pname = "modelio";
  version = "6.2.0";

  src = fetchurl {
    url = "https://github.com/ModelioOpenSource/Modelio/releases/download/v${version}/Modelio-Open-Source-${version}_64_Linux.tgz";
    hash = "sha256-cOjHlwOUGkrkK6aZR4HmO7NHqpTgCAnQ+byrsndsqgQ=";
  };
in
stdenv.mkDerivation {
  inherit pname version src;

  unpackPhase = ''
    runHook preUnpack
    mkdir -p source
    tar -xf "$src" -C source
    runHook postUnpack
  '';

  sourceRoot = "source";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    alsa-lib
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    fontconfig
    freetype
    gdk-pixbuf
    glib
    gtk3
    libdrm
    libgbm
    libGL
    libX11
    libXScrnSaver
    libXcomposite
    libXcursor
    libXdamage
    libXext
    libXfixes
    libXi
    libXrandr
    libXrender
    libXtst
    libxcb
    libxkbcommon
    nspr
    nss
    pango
    stdenv.cc.cc.lib
    wayland
    webkitgtk_4_1
    zlib
  ];

  # Eclipse SWT probes legacy WebKit1/WebKit3 libraries before falling back to WebKitGTK 4.1
  autoPatchelfIgnoreMissingDeps = [
    "libwebkitgtk-1.0.so.0"
    "libwebkitgtk-3.0.so.0"
    "libjavascriptcoregtk-3.0.so.0"
    "libodbc.so"
    "libodbcinst.so"
  ];

  installPhase = ''
    runHook preInstall

    mkdir -p $out/opt/modelio $out/bin

    # Unwrap single top-level directory if present
    top_dirs=(./*)
    if [ "''${#top_dirs[@]}" -eq 1 ] && [ -d "''${top_dirs[0]}" ]; then
      cp -r "''${top_dirs[0]}"/* $out/opt/modelio/
    else
      cp -r ./* $out/opt/modelio/
    fi

    bin_path=""
    for candidate in \
      "$out/opt/modelio/modelio.sh" \
      "$out/opt/modelio/modelio-open-source" \
      "$out/opt/modelio/modelio" \
      "$out/opt/modelio/Modelio"; do
      if [ -f "$candidate" ]; then
        chmod +x "$candidate"
        bin_path="$candidate"
        break
      fi
    done

    if [ -z "$bin_path" ]; then
      bin_path="$(find "$out/opt/modelio" -maxdepth 2 -type f -iname 'modelio*' \
        ! -name '*.ini' ! -name '*.png' ! -name '*.xpm' ! -name '*.svg' \
        ! -name '*.desktop' ! -name '*.xml' ! -name '*.jar' ! -name '*.txt' \
        | head -n 1 || true)"
      if [ -n "$bin_path" ] && [ -f "$bin_path" ]; then
        chmod +x "$bin_path"
      fi
    fi

    if [ -z "$bin_path" ] || [ ! -f "$bin_path" ]; then
      echo "Could not find modelio executable in $out/opt/modelio; directory contents:"
      ls -la "$out/opt/modelio"
      exit 1
    fi

    # Prune foreign OS/architecture JNA native libraries if bundled
    for jna_dir in "$out"/opt/modelio/plugins/com.sun.jna_*/com/sun/jna/*; do
      if [ -d "$jna_dir" ] && [ "$(basename "$jna_dir")" != "linux-x86-64" ]; then
        rm -rf "$jna_dir"
      fi
    done

    makeWrapper "$bin_path" "$out/bin/modelio" \
      --suffix PATH : "${temurin-bin-21}/bin" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ gtk3 webkitgtk_4_1 libGL cairo pango glib ]}"

    icon_file="$(find "$out/opt/modelio" -maxdepth 2 -type f \( -name 'icon.xpm' -o -name 'modelio*.png' -o -name 'icon.png' \) | head -n 1 || true)"
    if [ -n "$icon_file" ] && [ -f "$icon_file" ]; then
      ext="''${icon_file##*.}"
      install -m 444 -D "$icon_file" "$out/share/pixmaps/modelio.$ext"
    fi

    runHook postInstall
  '';

  meta = with lib; {
    description = "Open-source UML, BPMN, ArchiMate, and SysML modeling environment";
    homepage = "https://www.modelio.org/";
    license = licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "modelio";
  };
}

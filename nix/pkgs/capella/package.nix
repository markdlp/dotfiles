{ lib
, stdenv
, fetchurl
, autoPatchelfHook
, makeWrapper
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
  pname = "capella";
  version = "7.1.0";
  buildId = "7.1.0.202606231255";
  releaseDir = "7.1.0-S20260623";

  src = fetchurl {
    url = "https://download.eclipse.org/capella/core/products/stable/${releaseDir}/capella-${buildId}-linux-gtk-x86_64.tar.gz";
    hash = "sha256-6Ocrmk96jsJFrKBeieWCSqoKLkGSAMWMj3lq4wBmyoo=";
  };
in
stdenv.mkDerivation {
  inherit pname version src;

  sourceRoot = ".";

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

    mkdir -p $out/opt/capella $out/bin

    if [ -d "./capella" ]; then
      cp -r ./capella/* $out/opt/capella/
    else
      cp -r ./* $out/opt/capella/
    fi

    if [ ! -x "$out/opt/capella/capella" ]; then
      echo "Could not find capella binary in $out/opt/capella"
      exit 1
    fi

    # Prune foreign OS/architecture JNA native libraries (DragonFlyBSD, FreeBSD, etc.)
    for jna_dir in "$out"/opt/capella/plugins/com.sun.jna_*/com/sun/jna/*; do
      if [ -d "$jna_dir" ] && [ "$(basename "$jna_dir")" != "linux-x86-64" ]; then
        rm -rf "$jna_dir"
      fi
    done

    makeWrapper "$out/opt/capella/capella" "$out/bin/capella" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ gtk3 webkitgtk_4_1 libGL cairo pango glib ]}"

    if [ -f "$out/opt/capella/icon.xpm" ]; then
      install -m 444 -D "$out/opt/capella/icon.xpm" "$out/share/pixmaps/capella.xpm"
    fi

    runHook postInstall
  '';

  meta = with lib; {
    description = "Eclipse Capella open-source MBSE solution";
    homepage = "https://mbse-capella.org/";
    license = licenses.epl20;
    platforms = [ "x86_64-linux" ];
    mainProgram = "capella";
  };
}

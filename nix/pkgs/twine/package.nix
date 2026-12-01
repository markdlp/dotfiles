{ lib
, stdenv
, fetchurl
, unzip
, autoPatchelfHook
, makeWrapper
, copyDesktopItems
, makeDesktopItem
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
, libnotify
, libuuid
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
, libxshmfence
, nspr
, nss
, pango
, systemd
, wayland
}:

let
  pname = "twine";
  version = "2.12.1";

  src = fetchurl {
    url = "https://github.com/klembot/twinejs/releases/download/${version}/Twine-${version}-Linux-x64.zip";
    hash = "sha256-G9RzvKp0jj2A8DbSWhY4FzYWuhQ829LLhBDWBVCDq8I=";
  };

  desktopItem = makeDesktopItem {
    name = "twine";
    exec = "twine %U";
    icon = "twine";
    comment = "An open-source tool for telling interactive, nonlinear stories";
    desktopName = "Twine";
    genericName = "Interactive Fiction Tool";
    categories = [ "Development" "Game" ];
    terminal = false;
  };
in
stdenv.mkDerivation {
  inherit pname version src;

  nativeBuildInputs = [
    unzip
    autoPatchelfHook
    makeWrapper
    copyDesktopItems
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
    libnotify
    libuuid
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
    libxshmfence
    nspr
    nss
    pango
    stdenv.cc.cc.lib
    systemd
    wayland
  ];

  desktopItems = [ desktopItem ];

  unpackPhase = ''
    runHook preUnpack
    mkdir -p source
    unzip -q "$src" -d source
    runHook postUnpack
  '';

  sourceRoot = "source";

  installPhase = ''
    runHook preInstall

    mkdir -p $out/opt/twine $out/bin
    cp -r ./* $out/opt/twine/

    # Find the main Electron binary (Twine or twine)
    bin_path=""
    if [ -x "$out/opt/twine/Twine" ]; then
      bin_path="$out/opt/twine/Twine"
    elif [ -x "$out/opt/twine/twine" ]; then
      bin_path="$out/opt/twine/twine"
    else
      bin_path="$(find "$out/opt/twine" -maxdepth 2 -type f \( -name Twine -o -name twine \) | head -n 1)"
    fi

    if [ -z "$bin_path" ] || [ ! -e "$bin_path" ]; then
      echo "Could not find Twine executable in $out/opt/twine"
      exit 1
    fi
    chmod +x "$bin_path"

    makeWrapper "$bin_path" "$out/bin/twine" \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath [ libGL systemd wayland ]}" \
      --add-flags "\''${NIXOS_OZONE_WL:+--ozone-platform-hint=auto}"

    # Install icon if bundled in resources
    for icon in "$out"/opt/twine/resources/*.png "$out"/opt/twine/*.png; do
      if [ -f "$icon" ]; then
        install -m 444 -D "$icon" "$out/share/icons/hicolor/256x256/apps/twine.png"
        break
      fi
    done

    runHook postInstall
  '';

  meta = with lib; {
    description = "Open-source tool for telling interactive, nonlinear stories";
    homepage = "https://twinery.org/";
    license = licenses.gpl3Plus;
    platforms = [ "x86_64-linux" ];
    mainProgram = "twine";
  };
}

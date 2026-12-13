{ lib
, stdenv
, fetchurl
, makeWrapper
, copyDesktopItems
, makeDesktopItem
, temurin-bin-21
, unzip
}:

let
  pname = "vosviewer";
  version = "1.6.22";

  src = fetchurl {
    url = "https://www.vosviewer.com/downloads/VOSviewer_${version}_jar.zip";
    hash = "sha256-CyKnK8f7JUB49UnBpmLtnyXL84hORaTMERy3khGvcaA=";
  };

  desktopItem = makeDesktopItem {
    name = "vosviewer";
    exec = "vosviewer %F";
    icon = "vosviewer";
    comment = "Software tool for constructing and visualizing bibliometric networks";
    desktopName = "VOSviewer";
    genericName = "Bibliometric Network Visualizer";
    categories = [ "Science" "Education" ];
    terminal = false;
  };
in
stdenv.mkDerivation {
  inherit pname version src;

  nativeBuildInputs = [
    makeWrapper
    copyDesktopItems
    unzip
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

    mkdir -p $out/share/vosviewer $out/bin
    cp -r ./* $out/share/vosviewer/

    jar_path="$(find "$out/share/vosviewer" -maxdepth 2 -type f -name 'VOSviewer.jar' | head -n 1)"
    if [ -z "$jar_path" ] || [ ! -f "$jar_path" ]; then
      echo "Could not find VOSviewer.jar in $out/share/vosviewer"
      exit 1
    fi

    makeWrapper ${temurin-bin-21}/bin/java $out/bin/vosviewer \
      --set _JAVA_AWT_WM_NONREPARENTING 1 \
      --add-flags "-jar $jar_path"

    # Extract an icon from the JAR if present
    icon_entry="$(unzip -Z1 "$jar_path" | grep -E '(icon|logo|vosviewer).*\.(png)$' | head -n 1 || true)"
    if [ -n "$icon_entry" ]; then
      mkdir -p $out/share/icons/hicolor/256x256/apps
      unzip -p "$jar_path" "$icon_entry" > $out/share/icons/hicolor/256x256/apps/vosviewer.png 2>/dev/null || true
      [ -s $out/share/icons/hicolor/256x256/apps/vosviewer.png ] || rm -f $out/share/icons/hicolor/256x256/apps/vosviewer.png
    fi

    runHook postInstall
  '';

  meta = with lib; {
    description = "Software tool for constructing and visualizing bibliometric networks";
    homepage = "https://www.vosviewer.com/";
    license = licenses.unfree;
    platforms = platforms.unix;
    mainProgram = "vosviewer";
  };
}

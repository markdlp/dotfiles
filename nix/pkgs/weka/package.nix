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
  pname = "weka";
  version = "3.8.6";

  src = fetchurl {
    url = "mirror://sourceforge/weka/weka-3-8/${version}/weka-3-8-6.zip";
    hash = "sha256-fldAUzHwHAfthNng/6B1SM3fcId+RRj80BbBF+jG6Gc=";
  };

  desktopItem = makeDesktopItem {
    name = "weka";
    exec = "weka %F";
    icon = "weka";
    comment = "Collection of machine learning algorithms for data mining tasks";
    desktopName = "Weka";
    genericName = "Machine Learning Workbench";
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

    mkdir -p $out/share/weka $out/bin
    cp -r ./* $out/share/weka/

    jar_path="$(find "$out/share/weka" -maxdepth 2 -type f -name 'weka.jar' | head -n 1)"
    if [ -z "$jar_path" ] || [ ! -f "$jar_path" ]; then
      echo "Could not find weka.jar in $out/share/weka"
      exit 1
    fi

    makeWrapper ${temurin-bin-21}/bin/java $out/bin/weka \
      --set _JAVA_AWT_WM_NONREPARENTING 1 \
      --add-flags "--add-opens=java.base/java.lang=ALL-UNNAMED" \
      --add-flags "-jar $jar_path"

    icon_file="$(find "$out/share/weka" -maxdepth 3 -type f -iname '*weka*.png' | head -n 1 || true)"
    if [ -n "$icon_file" ] && [ -f "$icon_file" ]; then
      install -m 444 -D "$icon_file" $out/share/icons/hicolor/256x256/apps/weka.png
    fi

    runHook postInstall
  '';

  meta = with lib; {
    description = "Collection of machine learning algorithms for data mining tasks";
    homepage = "https://www.cs.waikato.ac.nz/ml/weka/";
    license = licenses.gpl3Plus;
    platforms = platforms.unix;
    mainProgram = "weka";
  };
}

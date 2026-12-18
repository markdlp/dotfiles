{
  lib,
  clangStdenv,
  fetchurl,
  autoPatchelfHook,
  addDriverRunpath,
  makeWrapper,
  writeShellScript,
  pkg-config,
  gnumake,
  bison,
  flex,
  perl,
  which,
  python3,
  qt6,
  openscenegraph,
  openmpi,
  libxml2,
  zlib,
  elfutils,
  lldb,
  gdb,
  graphviz,
  doxygen,
  xdg-utils,
  temurin-bin-21,
  # Eclipse RCP IDE (SWT / GTK3 / WebKitGTK / X11 / OpenGL) runtime dependencies
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  fontconfig,
  freetype,
  gdk-pixbuf,
  glib,
  gtk3,
  libdrm,
  libgbm,
  libGL,
  libGLU,
  libX11,
  libXScrnSaver,
  libXcomposite,
  libXcursor,
  libXdamage,
  libXext,
  libXfixes,
  libXi,
  libXrandr,
  libXrender,
  libXtst,
  libxcb,
  libxkbcommon,
  nspr,
  nss,
  pango,
  wayland,
  webkitgtk_4_1,
}:

let
  pname = "omnetpp";
  version = "6.5.0";

  src = fetchurl {
    url = "https://github.com/omnetpp/omnetpp/releases/download/omnetpp-${version}/omnetpp-${version}-linux-x86_64.tgz";
    hash = "sha256-1PQKHIvBeg2alaUrV/TAR2vRHv/ChQ7esnnQYIsNXL0=";
  };

  pythonEnv = python3.withPackages (
    ps: with ps; [
      packaging
      numpy
      scipy
      pandas
      matplotlib
      ipython
      posix-ipc
    ]
  );

  runtimeTools = [
    clangStdenv.cc
    gnumake
    pkg-config
    bison
    flex
    perl
    which
    pythonEnv
    openmpi
    lldb
    gdb
    graphviz
    doxygen
    xdg-utils
  ];

  ideRuntimeLibs = [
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
    libGLU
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
    clangStdenv.cc.cc.lib
    wayland
    webkitgtk_4_1
    zlib
  ];
  ideLauncher = writeShellScript "omnetpp-ide-launcher" ''
    set -euo pipefail

    IDE_BIN="$1"
    shift

    STATE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/omnetpp"
    CONFIG_DIR="$STATE_DIR/ide/configuration"
    DEFAULT_WORKSPACE="''${OMNETPP_WORKSPACE:-$HOME/Workspaces/omnetpp}"

    mkdir -p "$CONFIG_DIR" "$DEFAULT_WORKSPACE"

    has_config=0
    has_data=0
    for arg in "$@"; do
      case "$arg" in
        -configuration) has_config=1 ;;
        -data) has_data=1 ;;
      esac
    done

    EXTRA_ARGS=()
    if [ "$has_config" -eq 0 ]; then
      EXTRA_ARGS+=( -configuration "$CONFIG_DIR" )
    fi
    if [ "$has_data" -eq 0 ]; then
      EXTRA_ARGS+=( -data "$DEFAULT_WORKSPACE" )
    fi

    # Prepend NixOS / WSLg hardware OpenGL driver directories when present
    for gl_dir in /run/opengl-driver/lib /usr/lib/wsl/lib; do
      if [ -d "$gl_dir" ]; then
        export LD_LIBRARY_PATH="$gl_dir''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      fi
    done

    exec "$IDE_BIN" "''${EXTRA_ARGS[@]}" "$@"
  '';
in
clangStdenv.mkDerivation {
  inherit pname version src;

  # OMNeT++ compiles both release and debug (-O0) libraries; Nix's default fortify
  # breaks/warns under -O0 (matching upstream .opp_shell/flake.nix).
  hardeningDisable = [ "fortify" ];

  # Manually pass qtWrapperArgs to makeWrapper so both ELF binaries and scripts
  # receive consistent Qt6 / OMNETPP_ROOT environments without double-wrapping.
  dontWrapQtApps = true;

  # We compile directly inside $out/opt/omnetpp during installPhase so that
  # ./configure embeds the final immutable /nix/store path as OMNETPP_ROOT in
  # Makefile.inc and internal tool configs.
  dontConfigure = true;
  dontBuild = true;

  nativeBuildInputs = [
    autoPatchelfHook
    addDriverRunpath
    makeWrapper
    qt6.wrapQtAppsHook
    pkg-config
    gnumake
    bison
    flex
    perl
    which
    pythonEnv
    openmpi
  ];

  buildInputs = [
    qt6.qtbase
    qt6.qtsvg
    qt6.qtwayland
    qt6.qttools
    openscenegraph
    openmpi
    libxml2
    zlib
    elfutils
    pythonEnv
  ] ++ ideRuntimeLibs;

  # Eclipse SWT & bundled JustJ OpenJDK probe optional legacy libraries before falling back
  autoPatchelfIgnoreMissingDeps = [
    "libwebkitgtk-1.0.so.0"
    "libwebkitgtk-3.0.so.0"
    "libjavascriptcoregtk-3.0.so.0"
    "libodbc.so"
    "libodbcinst.so"
    "libawt_xawt.so"
  ];

  postPatch = ''
    patchShebangs .

    # Neutralize upstream NixOS `.opp_shell` flake hook in `setenv`: all build &
    # runtime dependencies are already provided declaratively by this derivation.
    if [ -f setenv ]; then
      sed -i 's|/etc/NIXOS|/etc/NIXOS_OMNETPP_DECLARATIVE|g' setenv
    fi
  '';

  installPhase = ''
    runHook preInstall

    export HOME="$TMPDIR/home"
    mkdir -p "$HOME" "$out/opt/omnetpp" "$out/bin"

    cp -a ./* "$out/opt/omnetpp/"
    rm -rf "$out/opt/omnetpp/.opp_shell"

    pushd "$out/opt/omnetpp" >/dev/null

    cp configure.user.dist configure.user
    cat >> configure.user <<EOF

    # --- Declarative NixOS configuration ---
    PREFER_CLANG=yes
    WITH_QTENV=yes
    WITH_OSG=yes
    WITH_OSGEARTH=no
    WITH_PARSIM=yes
    USE_CCACHE_PREFIX=no
    LDFLAGS="-L${pythonEnv}/lib -Wl,-rpath,${pythonEnv}/lib -Wl,-rpath,${lib.getLib elfutils}/lib"
    OSG_CFLAGS="-I${lib.getDev openscenegraph}/include"
    OSG_LIBS="-L${lib.getLib openscenegraph}/lib -Wl,-rpath,${lib.getLib openscenegraph}/lib -losg -losgDB -losgGA -losgViewer -losgUtil -lOpenThreads"
    EOF

    source ./setenv -q
    export OMNETPP_ROOT="$out/opt/omnetpp"
    export LD_LIBRARY_PATH="$out/opt/omnetpp/lib:${
      lib.makeLibraryPath [
        clangStdenv.cc.cc.lib
        libxml2
        zlib
        elfutils
        openmpi
        qt6.qtbase
        openscenegraph
      ]
    }''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

    ./configure \
      CC=clang \
      CXX=clang++

    # Build release and debug core/Qtenv/OpenMPI libraries and tools only,
    # leaving upstream samples/ pristine for `omnetpp-samples` and skipping XDG menu hooks.
    make -j"$NIX_BUILD_CORES" MODE=release base
    make -j"$NIX_BUILD_CORES" MODE=debug base

    patchShebangs "$out/opt/omnetpp/bin"

    # Drop intermediate .o build trees while keeping compiled libraries in lib/ and tools in bin/
    rm -rf "$out/opt/omnetpp/out"

    popd >/dev/null

    # Prune foreign OS/architecture native bundles inside Eclipse IDE plugins before autoPatchelf
    if [ -d "$out/opt/omnetpp/ide/plugins" ]; then
      for jna_dir in "$out"/opt/omnetpp/ide/plugins/com.sun.jna_*/com/sun/jna/*; do
        if [ -d "$jna_dir" ] && [ "$(basename "$jna_dir")" != "linux-x86-64" ]; then
          rm -rf "$jna_dir"
        fi
      done
      find "$out/opt/omnetpp/ide/plugins" -type f \( -name '*.dll' -o -name '*.dylib' -o -name '*.jnilib' \) -delete
    fi

    # Wrap all CLI & Qtenv executables in $out/bin (skip IDE launchers handled specially below)
    for prog in "$out"/opt/omnetpp/bin/*; do
      name="$(basename "$prog")"
      if [ ! -x "$prog" ] || [ "$name" = "omnetpp" ] || [ "$name" = "opp_ide" ]; then
        continue
      fi
      makeWrapper "$prog" "$out/bin/$name" \
        "''${qtWrapperArgs[@]}" \
        --set OMNETPP_ROOT "$out/opt/omnetpp" \
        --set __omnetpp_root_dir "$out/opt/omnetpp" \
        --set OMNETPP_RELEASE "omnetpp-${version}" \
        --prefix OMNETPP_IMAGE_PATH : "$out/opt/omnetpp/images" \
        --set-default QT_SELECT "6" \
        --set-default QT_LOGGING_RULES "*.warning=false;qt.qpa.*=false" \
        --prefix PATH : "$out/opt/omnetpp/bin:${lib.makeBinPath runtimeTools}" \
        --prefix PYTHONPATH : "$out/opt/omnetpp/python"
    done

    # Create smart Eclipse IDE launcher redirecting runtime state out of read-only /nix/store
    # and avoiding $HOME root dotfile clutter while defaulting workspace to ~/Workspaces/omnetpp.
    ide_bin="$out/opt/omnetpp/ide/opp_ide"
    if [ ! -x "$ide_bin" ]; then
      echo "Expected OMNeT++ Eclipse IDE binary at $ide_bin"
      exit 1
    fi

    makeWrapper "${ideLauncher}" "$out/bin/omnetpp" \
      --add-flags "$ide_bin" \
      "''${qtWrapperArgs[@]}" \
      --set OMNETPP_ROOT "$out/opt/omnetpp" \
      --set __omnetpp_root_dir "$out/opt/omnetpp" \
      --set OMNETPP_RELEASE "omnetpp-${version}" \
      --prefix OMNETPP_IMAGE_PATH : "$out/opt/omnetpp/images" \
      --set-default QT_SELECT "6" \
      --set-default QT_LOGGING_RULES "*.warning=false;qt.qpa.*=false" \
      --set-default LANG "en_US.UTF-8" \
      --set-default GDK_BACKEND "x11" \
      --set-default WEBKIT_DISABLE_DMABUF_RENDERER "1" \
      --prefix PATH : "$out/opt/omnetpp/bin:${lib.makeBinPath (runtimeTools ++ [ temurin-bin-21 ])}" \
      --prefix PYTHONPATH : "$out/opt/omnetpp/python" \
      --prefix LD_LIBRARY_PATH : "$out/opt/omnetpp/lib:${lib.makeLibraryPath ideRuntimeLibs}"

    ln -sfn "$out/bin/omnetpp" "$out/bin/opp_ide"

    # Install application icons for GNOME (body) and WSLg Start Menu (wsl)
    if [ -f "$out/opt/omnetpp/images/logo/logo128m.png" ]; then
      install -m 444 -D "$out/opt/omnetpp/images/logo/logo128m.png" \
        "$out/share/icons/hicolor/128x128/apps/omnetpp.png"
      install -m 444 -D "$out/opt/omnetpp/images/logo/logo128m.png" \
        "$out/share/pixmaps/omnetpp.png"
    elif [ -f "$out/opt/omnetpp/ide/icon.xpm" ]; then
      install -m 444 -D "$out/opt/omnetpp/ide/icon.xpm" \
        "$out/share/pixmaps/omnetpp.xpm"
    fi

    runHook postInstall
  '';

  preFixup = ''
    addAutoPatchelfSearchPath "$out/opt/omnetpp/lib"
    if [ -d "$out/opt/omnetpp/ide" ]; then
      while IFS= read -r dir; do
        addAutoPatchelfSearchPath "$dir"
      done < <(find "$out/opt/omnetpp/ide" -type d \( -name lib -o -name server -o -name jli \))
    fi
  '';

  postFixup = ''
    # Register NixOS /run/opengl-driver RPATH on compiled OpenGL/Qtenv libraries & IDE launcher
    for elf in "$out"/opt/omnetpp/lib/*.so* "$out/opt/omnetpp/ide/opp_ide"; do
      if [ -f "$elf" ] && [ ! -L "$elf" ]; then
        addDriverRunpath "$elf" || true
      fi
    done
  '';

  meta = with lib; {
    description = "Discrete event simulation environment with Qtenv 3D, OpenMPI, and Eclipse IDE";
    homepage = "https://omnetpp.org/";
    license = licenses.asl20; # Academic Public License / commercial dual-licensed; core tools ASL-compatible non-commercial academic use
    platforms = [ "x86_64-linux" ];
    mainProgram = "omnetpp";
  };
}

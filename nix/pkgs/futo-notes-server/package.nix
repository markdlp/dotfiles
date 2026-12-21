{
  lib,
  stdenvNoCC,
  fetchurl,
}:

let
  pname = "futo-notes-server";
  version = "0.8.1";

  sources = {
    aarch64-linux = {
      url = "https://gitlab.futo.org/api/v4/projects/547/packages/generic/futo-notes-server/v${version}/futo-notes-server_v${version}_linux_arm64";
      hash = "sha256-Yr/VZ87usEdIGhB+/fZwvA9rUFqfNykoftxCU77j0ZY=";
    };
    x86_64-linux = {
      url = "https://gitlab.futo.org/api/v4/projects/547/packages/generic/futo-notes-server/v${version}/futo-notes-server_v${version}_linux_amd64";
      hash = "sha256-o1GAgA72kk5qGH5AWB7NPBNUYGk4fC91NI63ybsBnRo=";
    };
  };

  source =
    sources.${stdenvNoCC.hostPlatform.system}
      or (throw "Unsupported system for ${pname}: ${stdenvNoCC.hostPlatform.system}");
in
stdenvNoCC.mkDerivation {
  inherit pname version;

  src = fetchurl {
    inherit (source) url hash;
  };

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  # Do not strip statically linked Go binaries
  dontStrip = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/bin/futo-notes-server"
    runHook postInstall
  '';

  meta = {
    description = "Self-hosted end-to-end encrypted sync server for FUTO Notes";
    homepage = "https://notes.futo.tech";
    # FUTO Source First License 1.1 (core-base enables nixpkgs.config.allowUnfree)
    license = lib.licenses.unfree;
    platforms = [
      "aarch64-linux"
      "x86_64-linux"
    ];
    mainProgram = "futo-notes-server";
  };
}

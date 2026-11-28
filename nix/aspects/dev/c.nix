{ ... }:

{
  flake.modules.nixos.dev-c =
    { pkgs, ... }:
    {
      # General C/C++ build, debugging, LSP, and code-navigation tools
      environment.systemPackages = with pkgs; [
        gnumake
        clang-tools
        universal-ctags
        bear
        gdb
      ];
    };
}

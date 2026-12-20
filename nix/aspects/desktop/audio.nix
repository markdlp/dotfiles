{ ... }:

{
  flake.modules.nixos.desktop-audio =
    { lib, pkgs, ... }:
    let
      makePluginPath =
        format:
        (lib.makeSearchPath format [
          "$HOME/.nix-profile/lib"
          "/run/current-system/sw/lib"
          "/etc/profiles/per-user/$USER/lib"
        ])
        + ":$HOME/.${format}";
    in
    {
      # --- PIPEWIRE JACK EMULATION & REAL-TIME AUDIO ---
      # Lets Ardour share audio cleanly with desktop apps instead of locking ALSA exclusively
      services.pipewire.jack.enable = true;

      users.users.mark.extraGroups = [ "audio" ];

      security.pam.loginLimits = [
        {
          domain = "@audio";
          item = "memlock";
          type = "-";
          value = "unlimited";
        }
        {
          domain = "@audio";
          item = "rtprio";
          type = "-";
          value = "95";
        }
      ];

      # --- AUDIO PLUGIN DISCOVERY (LV2 / VST3 / CLAP) ---
      environment.pathsToLink = [
        "/lib/lv2"
        "/lib/vst3"
        "/lib/clap"
      ];

      environment.sessionVariables = {
        LV2_PATH = makePluginPath "lv2";
        VST3_PATH = makePluginPath "vst3";
        CLAP_PATH = makePluginPath "clap";
      };

      # --- DAW & OPEN-SOURCE SYNTH / FX STACK ---
      environment.systemPackages = with pkgs; [
        ardour
        surge-xt
        lsp-plugins
      ];
    };
}

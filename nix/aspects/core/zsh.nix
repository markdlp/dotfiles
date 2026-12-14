{ ... }:

{
  flake.modules.nixos.core-zsh =
    { pkgs, ... }:
    {
      # --- ZSH & OH-MY-ZSH ---
      programs.zsh = {
        enable = true;

        shellInit = ''
          if [ -d "$HOME/.cache/oh-my-zsh/completions" ]; then
            chmod -R u+w "$HOME/.cache/oh-my-zsh/completions" 2>/dev/null || true
          fi
        '';

        ohMyZsh = {
          enable = true;
          plugins = [
            "git"
            "sudo"
            "docker"
          ];
        };

        # Standardized modern shell prompt with Oh-My-Posh (Catppuccin Mocha theme)
        # followed by post-oh-my-zsh ZLE keybinding hardening.
        promptInit = ''
          eval "$(${pkgs.oh-my-posh}/bin/oh-my-posh init zsh --config ${pkgs.oh-my-posh}/share/oh-my-posh/themes/catppuccin_mocha.omp.json)"

          # Explicit ZLE line-editing bindings (applied after oh-my-zsh so nothing overrides them)
          bindkey -e
          bindkey '^?' backward-delete-char
          bindkey '^H' backward-delete-char
          bindkey '^[[3~' delete-char
          bindkey '^[[3;5~' kill-word
          bindkey '^[[127;5u' backward-kill-word
          bindkey '^[[H' beginning-of-line
          bindkey '^[[1~' beginning-of-line
          bindkey '^[OH' beginning-of-line
          bindkey '^[[F' end-of-line
          bindkey '^[[4~' end-of-line
          bindkey '^[OF' end-of-line
          bindkey '^[[1;5D' backward-word
          bindkey '^[[1;5C' forward-word
          bindkey '^[[1;3D' backward-word
          bindkey '^[[1;3C' forward-word
          bindkey '^[[2~' overwrite-mode
          bindkey '^[[Z' reverse-menu-complete

          if [[ -n "''${terminfo[kdch1]:-}" ]]; then bindkey "''${terminfo[kdch1]}" delete-char; fi
          if [[ -n "''${terminfo[khome]:-}" ]]; then bindkey "''${terminfo[khome]}" beginning-of-line; fi
          if [[ -n "''${terminfo[kend]:-}" ]]; then bindkey "''${terminfo[kend]}" end-of-line; fi
          if [[ -n "''${terminfo[kich1]:-}" ]]; then bindkey "''${terminfo[kich1]}" overwrite-mode; fi
          if [[ -n "''${terminfo[kcbt]:-}" ]]; then bindkey "''${terminfo[kcbt]}" reverse-menu-complete; fi

          # Keep terminal in application mode while ZLE is active so terminfo keys match
          if (( ''${+terminfo[smkx]} )) && (( ''${+terminfo[rmkx]} )); then
            function _zle_application_mode_start() { echoti smkx; }
            function _zle_application_mode_stop() { echoti rmkx; }
            autoload -Uz add-zle-hook-widget
            add-zle-hook-widget zle-line-init _zle_application_mode_start
            add-zle-hook-widget zle-line-finish _zle_application_mode_stop
          fi

          # Jujutsu (jj) dynamic shell completions (loaded after oh-my-zsh compinit)
          if command -v jj >/dev/null 2>&1 && (( ''${+functions[compdef]} )); then
            source <(COMPLETE=zsh jj)
          fi
        '';

        # Terminfo safety fallback & Kitty SSH pass-through (runs before oh-my-zsh)
        interactiveShellInit = ''
          # Graceful TERM fallback if logged into a host without xterm-kitty terminfo
          if [[ "''${TERM:-}" == "xterm-kitty" ]] && command -v infocmp >/dev/null 2>&1; then
            if ! infocmp "$TERM" >/dev/null 2>&1; then
              export TERM="xterm-256color"
            fi
          fi

          # Ensure TTY erase character matches Kitty/modern terminals (^?)
          if [[ -t 0 ]]; then
            stty erase '^?' 2>/dev/null || true
          fi

          # Smart SSH wrapper: auto-use `kitten ssh` for interactive TTYs inside Kitty
          # while leaving control/tunneling/batch/piped SSH invocations untouched.
          if command -v kitten >/dev/null 2>&1; then
            alias kssh='kitten ssh'
            alias ssh-plain='command ssh'
            function ssh() {
              if [[ -n "''${KITTY_WINDOW_ID:-}" && -t 0 && -t 1 ]]; then
                local arg use_plain=0
                for arg in "$@"; do
                  case "$arg" in
                    -N|-f|-G|-O|-W|-V|-T|-s|-S|-M|-n|*BatchMode=yes*)
                      use_plain=1
                      break
                      ;;
                  esac
                done
                if [[ "$use_plain" -eq 0 ]]; then
                  kitten ssh "$@"
                  return $?
                fi
              fi
              command ssh "$@"
            }
          fi
        '';

        shellAliases = {
          cat = "bat";
          nano = "micro";
          ls = "ls --color=auto";
          ll = "ls -la";

          # Detached background rebuilds & session helpers
          rebuild-waist-bg = "job-run -s rebuild-waist 'nixos-rebuild switch --flake ~/dotfiles/nix#waist --target-host waist.local --sudo'";
          
          rebuild-waist-40c3-bg = "job-run -s rebuild-waist-40c3 'nixos-rebuild switch --flake ~/Documents/40c3_attempt#waist --override-input dotfiles path:/home/mark/dotfiles/nix --target-host waist.local --sudo'";
          
          rebuild-body-bg = "job-run -s rebuild-body 'nixos-rebuild switch --flake ~/dotfiles/nix#body --sudo'";
          rebuild-wsl-bg = "job-run -s rebuild-wsl 'nixos-rebuild switch --flake ~/dotfiles/nix#wsl --sudo'";
        };
      };

      environment.systemPackages = with pkgs; [
        oh-my-posh
      ];

      # --- NERD FONTS FOR TERMINAL ICONS ---
      fonts = {
        packages = with pkgs; [
          nerd-fonts.meslo-lg
          nerd-fonts.fira-code
        ];

        fontconfig = {
          enable = true;
          defaultFonts = {
            monospace = [
              "MesloLGS Nerd Font Mono"
              "FiraCode Nerd Font Mono"
              "DejaVu Sans Mono"
            ];
          };
        };
      };
    };
}

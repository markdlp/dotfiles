{ ... }:

{
  flake.modules.nixos.desktop-kitty =
    { pkgs, ... }:
    let
      # --- ANSI-AWARE NEOVIM SCROLLBACK PAGER ---
      kitty-scrollback-pager = pkgs.writeShellScriptBin "kitty-scrollback-pager" ''
        set -euo pipefail

        TMP_FILE=$(${pkgs.coreutils}/bin/mktemp /tmp/kitty-scrollback-XXXXXX)
        ${pkgs.coreutils}/bin/cat > "$TMP_FILE"

        exec ${pkgs.neovim}/bin/nvim -u NONE -n \
          -c 'set clipboard=unnamedplus ignorecase smartcase scrolloff=4 laststatus=0 showtabline=0 signcolumn=no nonumber norelativenumber' \
          -c 'nnoremap <silent> q :qa!<CR>' \
          -c "lua local b = vim.api.nvim_get_current_buf(); local t = vim.api.nvim_open_term(b, {}); local f = assert(io.open('$TMP_FILE', 'rb')); vim.api.nvim_chan_send(t, f:read('*a')); f:close(); os.remove('$TMP_FILE'); vim.defer_fn(function() vim.cmd('normal! G') end, 25)" \
          </dev/tty >/dev/tty 2>&1
      '';

      kittyConf = ''
        # ==============================================================================
        # KITTY TERMINAL CONFIGURATION (Catppuccin Mocha + Hardened SSH + Tmux-Safe)
        # ==============================================================================

        # --- TERMINAL, SHELL & DISPLAY ---
        term xterm-kitty
        shell .
        editor ${pkgs.neovim}/bin/nvim
        shell_integration enabled
        linux_display_server auto

        # --- TYPOGRAPHY & NERD FONT GLYPHS ---
        font_family      MesloLGS Nerd Font Mono
        bold_font        auto
        italic_font      auto
        bold_italic_font auto
        font_size        11.0

        # Disable ligatures directly under the cursor while editing
        disable_ligatures cursor
        modify_font cell_height 105%
        box_drawing_scale 0.001, 1, 1.5, 2

        # Ensure Nerd Font symbols & Powerline glyphs always resolve crisply
        symbol_map U+E0A0-U+E0A3,U+E0B0-U+E0D7,U+E200-U+E2A9,U+E300-U+E3E3,U+E5FA-U+E6B5,U+E700-U+E7C5,U+EA60-U+EC1E,U+ED00-U+EFC1,U+F000-U+F2FF,U+F300-U+F375,U+F400-U+F533,U+F0001-U+F1AF0 MesloLGS Nerd Font Mono

        # --- CURSOR & SMOOTH TRAIL ---
        cursor_shape beam
        cursor_beam_thickness 1.5
        cursor_blink_interval 0.5
        cursor_stop_blinking_after 15.0
        cursor_trail 3
        cursor_trail_decay 0.1 0.4
        cursor_trail_start_threshold 2

        # --- CATPPUCCIN MOCHA PALETTE ---
        foreground              #cdd6f4
        background              #1e1e2e
        selection_foreground    #1e1e2e
        selection_background    #f5e0dc

        cursor                  #f5e0dc
        cursor_text_color       #1e1e2e
        url_color               #f5e0dc

        active_border_color     #b4befe
        inactive_border_color   #45475a
        bell_border_color       #f9e2af

        wayland_titlebar_color  #1e1e2e
        macos_titlebar_color    #1e1e2e

        active_tab_foreground   #11111b
        active_tab_background   #cba6f7
        inactive_tab_foreground #cdd6f4
        inactive_tab_background #181825
        tab_bar_background      #11111b

        mark1_foreground #1e1e2e
        mark1_background #b4befe
        mark2_foreground #1e1e2e
        mark2_background #cba6f7
        mark3_foreground #1e1e2e
        mark3_background #74c7ec

        color0  #45475a
        color8  #585b70
        color1  #f38ba8
        color9  #f38ba8
        color2  #a6e3a1
        color10 #a6e3a1
        color3  #f9e2af
        color11 #f9e2af
        color4  #89b4fa
        color12 #89b4fa
        color5  #f5c2e7
        color13 #f5c2e7
        color6  #94e2d5
        color14 #94e2d5
        color7  #bac2de
        color15 #a6adc8

        # --- OPACITY & WINDOW CHROME ---
        background_opacity         0.90
        dynamic_background_opacity yes
        window_border_width        1pt
        draw_minimal_borders       yes
        window_padding_width       6
        single_window_margin_width 0
        inactive_text_alpha        0.80

        # --- TAB BAR (TOP POWERLINE TO AVOID COLLIDING WITH BOTTOM TMUX BAR) ---
        tab_bar_edge            top
        tab_bar_min_tabs        2
        tab_bar_style           powerline
        tab_powerline_style     slanted
        tab_title_max_length    32
        tab_title_template      "{fmt.fg.red}{bell_symbol}{activity_symbol}{fmt.fg.tab}{index}:{title}{sup.num_windows if num_windows > 1 else '''}"

        # --- LAYOUTS ---
        enabled_layouts splits:split_axis=auto,tall:bias=55,fat:bias=60,stack,grid

        # --- PERFORMANCE & SCROLLBACK ---
        repaint_delay                 8
        input_delay                   2
        sync_to_monitor               yes
        scrollback_lines              50000
        scrollback_pager_history_size 50
        scrollback_pager              ${kitty-scrollback-pager}/bin/kitty-scrollback-pager
        wheel_scroll_multiplier       5.0

        # --- BELL, ALERTS & CLOSE SAFETY ---
        enable_audio_bell       no
        visual_bell_duration    0.12
        visual_bell_color       #313244
        window_alert_on_bell    yes
        bell_on_tab             "󰂞 "
        confirm_os_window_close -1 count-background

        # --- REMOTE CONTROL (SOCKET-ONLY FOR SECURITY) ---
        allow_remote_control socket-only
        listen_on            unix:@kitty-{kitty_pid}

        # --- CLIPBOARD & URL ERGONOMICS ---
        clipboard_control     write-clipboard write-primary read-clipboard read-primary
        clipboard_max_size    512
        copy_on_select        yes
        strip_trailing_spaces smart
        mouse_hide_wait       2.0
        detect_urls           yes
        url_style             curly
        open_url_with         default

        # ==============================================================================
        # KEYBINDINGS (STRICTLY Ctrl+Shift SO TMUX Ctrl-Space & Ctrl-hjkl NEVER COLLIDE)
        # ==============================================================================
        kitty_mod ctrl+shift

        # --- KEYBOARD / LINE-EDITING PASS-THROUGH ---
        map ctrl+backspace send_text all \x1b[127;5u
        map ctrl+delete    send_text all \x1b[3;5~

        # --- CLIPBOARD ---
        map kitty_mod+c copy_to_clipboard
        map kitty_mod+v paste_from_clipboard

        # --- SPLITS & WINDOWS ---
        map kitty_mod+enter launch --location=split --cwd=current
        map kitty_mod+\     launch --location=vsplit --cwd=current
        map kitty_mod+-     launch --location=hsplit --cwd=current
        map kitty_mod+w     close_window
        map kitty_mod+h     neighboring_window left
        map kitty_mod+j     neighboring_window down
        map kitty_mod+k     neighboring_window up
        map kitty_mod+l     neighboring_window right
        map kitty_mod+r     start_resizing_window
        map kitty_mod+z     toggle_layout stack
        map kitty_mod+space next_layout

        # --- TABS ---
        map kitty_mod+t     new_tab_with_cwd
        map kitty_mod+q     close_tab
        map kitty_mod+right next_tab
        map kitty_mod+left  previous_tab
        map kitty_mod+.     move_tab_forward
        map kitty_mod+,     move_tab_backward
        map kitty_mod+alt+t set_tab_title

        # --- SCROLLBACK & SHELL INTEGRATION ---
        map kitty_mod+s         show_scrollback
        map kitty_mod+g         show_last_command_output
        map kitty_mod+x         scroll_to_prompt -1
        map kitty_mod+n         scroll_to_prompt 1
        map kitty_mod+up        scroll_line_up
        map kitty_mod+down      scroll_line_down
        map kitty_mod+page_up   scroll_page_up
        map kitty_mod+page_down scroll_page_down

        # --- KITTENS (HINTS, UNICODE, CONFIG RELOAD) ---
        map kitty_mod+u   kitten unicode_input
        map kitty_mod+e   open_url_with_hints
        map kitty_mod+p>f kitten hints --type path --program -
        map kitty_mod+p>h kitten hints --type hash --program -
        map kitty_mod+p>i kitten hints --type ip --program -
        map kitty_mod+p>l kitten hints --type line --program -
        map kitty_mod+f5  load_config_file
      '';

      sshConf = ''
        # ==============================================================================
        # KITTY SSH KITTEN CONFIGURATION (~/.config/kitty/ssh.conf)
        # ==============================================================================

        # --- GLOBAL DEFAULTS ---
        share_connections      yes
        shell_integration      inherited
        remote_kitty           if-needed
        forward_remote_control no
        env                    COLORTERM=truecolor

        # --- HOME INFRASTRUCTURE: WAIST (RASPBERRY PI 4) ---
        hostname waist.local myWaist
        env KITTY_SSH_HOST=waist

        # --- EXTERNAL CLOUD VM: MYHAIR ---
        hostname snf-889095.vm.okeanos.grnet.gr myHair
        env KITTY_SSH_HOST=myHair
      '';
    in
    {
      # Declarative XDG & user-level Kitty configuration
      environment.etc."xdg/kitty/kitty.conf".text = kittyConf;
      environment.etc."xdg/kitty/ssh.conf".text = sshConf;

      # Ensure kitten ssh always finds ssh.conf at ~/.config/kitty/ssh.conf
      systemd.user.tmpfiles.rules = [
        "d %h/.config/kitty 0755 - - -"
        "L+ %h/.config/kitty/ssh.conf - - - - /etc/xdg/kitty/ssh.conf"
      ];

      environment.systemPackages = with pkgs; [
        kitty
        kitty.terminfo
        kitty-scrollback-pager
      ];
    };
}

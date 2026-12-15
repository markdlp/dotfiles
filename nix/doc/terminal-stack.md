# Terminal Stack, Multiplexing & Shell Internals

This document covers the architecture, helper scripts, and complete per-tool keybinding tables for the layered terminal stack: **Kitty** (`desktop-kitty`), **Tmux** (`core-tmux`), **Zsh** (`core-zsh`), and **aerc + `mail-later`** (`core-mail`, backed by `services-mail-queue` on `waist`).

*(For the quick daily Cross-Tool Functionality Matrix, see the [root `README.md`](../../README.md#terminal-stack--keybindings).)*

---

## 1. Non-Colliding Modifier Architecture

Shortcuts are partitioned by modifier prefix so outer layers never intercept inner tools:

- **Kitty (`desktop-kitty`)**: Uses `kitty_mod = ctrl+shift` exclusively. Top powerline tab bar (`tab_bar_edge = top`) avoids colliding visually with Tmux's bottom status bar.
- **Tmux (`core-tmux`)**: Uses `Ctrl-Space` as its prefix (`Ctrl-Space` then `Space` sends a literal `Ctrl-Space`), 1-based window/pane indexing, `escape-time 0`, and `vim-tmux-navigator` on raw `Ctrl-h/j/k/l` and `Ctrl-\`.
- **Zsh (`core-zsh`)**: Runs Emacs ZLE (`bindkey -e`) hardened *after* Oh-My-Zsh loads, consuming CSI-u extended sequences (`\x1b[127;5u` for `Ctrl+Backspace`, `\x1b[3;5~` for `Ctrl+Delete`) passed through by Kitty and Tmux (`extended-keys on`, `extended-keys-format csi-u`).

---

## 2. Helper Scripts & Custom Wrappers Internals

### `job-run` — Detached Tmux Job Runner ([`aspects/core/tmux.nix`](../aspects/core/tmux.nix))

Spawns long-running commands (such as kernel compilations or `rebuild-*-bg` aliases) inside isolated, persistent Tmux sessions:

```zsh
job-run [-s|--session <name>] [-a|--attach] <command...>
```

- **Execution & Logging**: Generates a temporary runner wrapper, captures `PIPESTATUS[0]` and wall-clock duration, and tees live stdout/stderr to `~/.local/state/tmux-jobs/<session>-<YYYYMMDD_HHMMSS>.log`.
- **Alerts & Inspection**: Emits a terminal bell (`\a`), sends a desktop notification via `notify-send` (`normal` urgency on exit `0`, `critical` on failure), and holds the Tmux window open on a summary banner until `[Enter]` is pressed so failures never vanish silently.

### `tmux-sessionizer` — Fuzzy Workspace Switcher ([`aspects/core/tmux.nix`](../aspects/core/tmux.nix))

Bound to `Ctrl-Space` then `f` (or runnable directly as `tmux-sessionizer [path]`):
- Scans `~/dotfiles`, `~/projects`, `~/src`, and `~/dev` up to depth 2.
- Opens an `fzf --tmux center,70%,60%` popup, creates a detached session rooted at the chosen directory if one does not already exist, and switches/attaches the client seamlessly.

### `ssh-tmux` & Smart `kitten ssh` ([`aspects/core/tmux.nix`](../aspects/core/tmux.nix) & [`aspects/core/zsh.nix`](../aspects/core/zsh.nix))

- **Interactive `ssh` Function (`zsh.nix`)**: When invoked interactively inside a Kitty window (`$KITTY_WINDOW_ID` set with TTY stdin/stdout), `ssh` automatically delegates to `kitten ssh` to propagate terminfo and shell integration (`~/.config/kitty/ssh.conf`), while automatically bypassing `kitten` for non-interactive/control flags (`-N`, `-f`, `-G`, `-O`, `-W`, `-T`, `-M`, `BatchMode=yes`) so `git`, `rsync`, `scp`, and `nixos-rebuild` are never disrupted.
  - Explicit overrides: `kssh` forces `kitten ssh`; `ssh-plain` forces raw OpenSSH `command ssh`.
- **`ssh-tmux <host> [session]` (`tmux.nix`)**: Connects to `<host>` (using `kitten ssh` when inside Kitty) and runs `tmux new-session -A -s <session>` (defaulting to `main`) without putting forced `tmux` attach logic into remote `.zshrc` files where it would break SFTP/automation.

### `kitty-scrollback-pager` & OSC 52 Clipboard

- **Zero-Config Neovim Scrollback (`desktop/kitty.nix`)**: Pressing `Ctrl+Shift+s` pipes up to 50 MB / 50,000 lines of Kitty scrollback into `nvim -u NONE -n` via `nvim_open_term`, preserving full ANSI colors, Vim search (`/`, `n`, `N`), visual yanking to system clipboard (`clipboard=unnamedplus`), and instant exit on `q`.
- **OSC 52 Passthrough (`core/tmux.nix`)**: `set -s set-clipboard on` and `allow-passthrough on` paired with `tmux-yank` sync selections made inside local, WSL, or remote SSH Tmux copy-mode directly to the host OS clipboard.

---

## 3. Kitty Keybindings Reference ([`aspects/desktop/kitty.nix`](../aspects/desktop/kitty.nix))

All Kitty shortcuts use `kitty_mod = Ctrl+Shift` unless noted otherwise.

### Splits, Windows & Layouts

| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Shift+Enter` | Open new split in current working directory (auto axis) |
| `Ctrl+Shift+\` | Open vertical split (side-by-side) in current working directory |
| `Ctrl+Shift+-` | Open horizontal split (top/bottom) in current working directory |
| `Ctrl+Shift+w` | Close current Kitty window/split |
| `Ctrl+Shift+h` / `j` / `k` / `l` | Focus neighboring Kitty window (Left / Down / Up / Right) |
| `Ctrl+Shift+r` | Enter interactive window resize mode |
| `Ctrl+Shift+z` | Toggle `stack` layout (zoom/unzoom active window) |
| `Ctrl+Shift+Space` | Cycle layouts (`splits`, `tall`, `fat`, `stack`, `grid`) |

### Tabs (Top Powerline Bar)

| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Shift+t` | Open new tab in current working directory |
| `Ctrl+Shift+q` | Close current tab |
| `Ctrl+Shift+Right` / `Left` | Switch to next / previous tab |
| `Ctrl+Shift+.` / `,` | Move current tab forward / backward |
| `Ctrl+Shift+Alt+t` | Rename / set custom tab title |

### Scrollback, Shell Integration & Prompts

| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Shift+s` | Open full scrollback in ANSI-aware Neovim pager (`q` to close) |
| `Ctrl+Shift+g` | View last command output in pager |
| `Ctrl+Shift+x` / `n` | Jump to previous / next shell prompt |
| `Ctrl+Shift+Up` / `Down` | Scroll one line up / down |
| `Ctrl+Shift+PageUp` / `PageDown` | Scroll one page up / down |

### Clipboard, Kittens & Pass-Through

| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Shift+c` / `v` | Copy to / paste from system clipboard (`copy_on_select` is also enabled) |
| `Ctrl+Shift+u` | Open Unicode / Nerd Font glyph input picker (`kitten unicode_input`) |
| `Ctrl+Shift+e` | Open URLs using keyboard hints (`open_url_with_hints`) |
| `Ctrl+Shift+p` then `f` | Hints: pick and insert a file path |
| `Ctrl+Shift+p` then `h` | Hints: pick and insert a Git commit hash |
| `Ctrl+Shift+p` then `i` | Hints: pick and insert an IP address |
| `Ctrl+Shift+p` then `l` | Hints: pick and insert an entire line |
| `Ctrl+Shift+F5` | Reload `kitty.conf` |
| `Ctrl+Backspace` / `Ctrl+Delete` | Pass-through CSI-u sequences for Zsh word deletion |

---

## 4. Tmux Keybindings Reference ([`aspects/core/tmux.nix`](../aspects/core/tmux.nix))

**Prefix:** `Ctrl-Space` (press `Ctrl-Space` then `Space` to send a literal `Ctrl-Space` to an inner app).

### Sessions & Workspaces

| Shortcut | Action |
| :--- | :--- |
| `Ctrl-Space` then `f` | Fuzzy workspace switcher (`tmux-sessionizer` with `fzf`) |
| `Ctrl-Space` then `d` | Detach from current session (`tmux attach` or `tmux attach -t <name>` to reattach) |
| `Ctrl-Space` then `s` | Interactive session/window tree switcher |
| `Ctrl-Space` then `$` | Rename current session |
| `Ctrl-Space` then `Ctrl-s` | Save session layout & pane contents (`tmux-resurrect`, auto-saved every 15m via `continuum`) |
| `Ctrl-Space` then `Ctrl-r` | Restore saved session (`tmux-resurrect`, auto-restored on start via `continuum`) |

### Panes & Windows (1-Based Indexing)

| Shortcut | Action |
| :--- | :--- |
| `Ctrl-Space` then `\|` | Side-by-side split in current working directory |
| `Ctrl-Space` then `-` | Top/bottom split in current working directory |
| `Ctrl-Space` then `c` | New window in current working directory |
| `Ctrl-h` / `j` / `k` / `l` *(no prefix)* | Seamless pane/split navigation across Tmux & Vim (`vim-tmux-navigator`) |
| `Ctrl-\` *(no prefix)* | Switch to previous Tmux pane / Vim split |
| `Ctrl-Space` then `Ctrl-l` | Clear terminal screen (replaces `Ctrl-l` inside Tmux) |
| `Ctrl-Space` then `z` | Zoom / unzoom active pane |
| `Ctrl-Space` then `Ctrl-Space` | Jump to last active window |
| `Ctrl-Space` then `1`–`9` / `n` / `p` | Switch window by number / next / previous |
| `Ctrl-Space` then `w` | Interactive window & pane preview tree |
| `Ctrl-Space` then `,` | Rename current window |
| `Ctrl-Space` then `x` / `&` | Close current pane / kill current window |
| `Ctrl-Space` then `Ctrl-Arrow` | Resize active pane |

### Vi Copy Mode & Clipboard (`tmux-yank` + OSC 52)

| Shortcut | Action |
| :--- | :--- |
| `Ctrl-Space` then `[` | Enter Vi copy mode (`q` or `Esc` to exit) |
| `v` *(in copy mode)* | Begin selection |
| `y` *(in copy mode)* | Copy selection to system clipboard via OSC 52 & exit copy mode |
| `Y` / `M-y` *(in copy mode)* | Paste / copy & immediately paste |
| `!` *(in copy mode)* | Copy selection without trailing newline |
| `Ctrl-Space` then `y` | Copy current shell command line (`tmux-yank`) |
| `Ctrl-Space` then `Y` | Copy current pane working directory (`tmux-yank`) |
| `Ctrl-Space` then `]` | Paste most recent Tmux buffer |

---

## 5. Zsh Line-Editing Reference ([`aspects/core/zsh.nix`](../aspects/core/zsh.nix))

| Shortcut | Action |
| :--- | :--- |
| `Ctrl+Backspace` | Delete word backward (`backward-kill-word`) |
| `Ctrl+Delete` | Delete word forward (`kill-word`) |
| `Ctrl+Left` / `Alt+Left` | Jump backward one word |
| `Ctrl+Right` / `Alt+Right` | Jump forward one word |
| `Home` / `End` | Jump to start / end of command line |
| `Shift+Tab` | Reverse cycle through completion menu |
| `Ctrl+l` | Clear screen *(use `Ctrl-Space` `Ctrl-l` inside Tmux)* |
| `Esc` `Esc` | Prefix current/previous command with `sudo` (`oh-my-zsh` `sudo` plugin) |

---

## 6. Terminal Email (`aerc`) & Scheduled Delivery (`mail-later`)

Configured across `body` and `wsl` in [`aspects/core/mail.nix`](../aspects/core/mail.nix), paired with the 1-minute dispatcher on `waist` in [`aspects/services/mail-queue.nix`](../aspects/services/mail-queue.nix).

### 6.1 Launching & Authentication (`body` vs. `wsl`)

`aerc` retrieves your Gmail App Password dynamically via `aerc-gmail-cred` without storing plaintext credentials in `/etc/aerc/accounts.conf`:

- **`body` (GNOME Keyring)**: Run `aerc-store-cred` once to cache `GMAIL_APP_PASSWORD` in GNOME Keyring via `secret-tool`. Afterwards, launch `aerc` directly without unlocking Bitwarden.
- **`wsl` (or headless shells without Keyring)**: Unlock Bitwarden in your shell first, then launch `aerc` — `aerc-gmail-cred` falls back to `secretspec get -f ~/dotfiles/secretspec.toml GMAIL_APP_PASSWORD` using [`secretspec.toml`](../../secretspec.toml):
  ```zsh
  export BW_SESSION=$(bw unlock --raw)
  aerc
  ```

### 6.2 Core `aerc` Keybindings

Custom bindings in `/etc/aerc/binds.conf` merge on top of `aerc`'s built-in defaults.

#### Message List (`[messages]`)

| Shortcut | Action |
| :--- | :--- |
| `j` / `k` | Move down / up in message list |
| `Enter` | Open highlighted message in viewer |
| `C` | Compose a new email |
| `rr` / `rq` | Reply (plain / quoted) |
| `ra` / `Rq` | Reply all (plain / quoted) |
| `f` | Forward message |
| `a` | Archive message (`[Gmail]/All Mail`) |
| `d` / `D` | Mark for deletion / permanently delete |
| `J` / `K` | Switch to next / previous folder |
| `/` / `\` | Search folder / filter message list |
| `gt` / `gT` | Switch to next / previous `aerc` tab |
| `:` | Enter `aerc` command mode |
| `q` | Quit `aerc` |

#### Message Viewer (`[view]`)

HTML emails render inline using `w3m`.

| Shortcut | Action |
| :--- | :--- |
| `j` / `k` | Scroll message body down / up |
| `J` / `K` | View next / previous message |
| `o` | Open selected MIME part / attachment |
| `S` | Save selected MIME part / attachment to disk |
| `H` | Toggle full email headers |
| `rq` / `rr` | Reply (quoted / plain) |
| `f` | Forward message |
| `q` | Close message viewer and return to list |

#### Compose & Review (`[compose]` & `[compose::review]`)

Use `Tab` / `Shift+Tab` to move between header fields (`To`, `From`, `Subject`, `Cc`/`Bcc`, `X-Send-At`) and the `micro` body editor *(inside Tmux, raw `Ctrl-j`/`Ctrl-k` are claimed by `vim-tmux-navigator`, so use `Tab` / `Shift+Tab`)*. In `micro`, save with `Ctrl+s` and exit to the review screen with `Ctrl+q`.

| Shortcut | Action |
| :--- | :--- |
| `y` | Send immediately via Gmail SMTP (Gmail auto-saves to `[Gmail]/Sent Mail`) |
| `L` *(custom)* | Queue for delayed send on `waist` via `mail-later enqueue` (uses `X-Send-At:` if filled, or prompts for a time such as `tomorrow 09:00` or `+2 hours`) |
| `e` | Re-edit message in `micro` |
| `a` | Attach a file |
| `p` | Postpone draft to `[Gmail]/Drafts` |
| `q` | Close / abort compose tab (**press `q` after `L` confirms queueing** so you do not also press `y` and send immediately) |

### 6.3 Managing Scheduled Emails (`mail-later` CLI)

`waist` polls `/var/lib/mail-queue/pending` every minute via `mail-queue-dispatch.timer` and posts delivery/failure alerts to `http://waist.local:2586/mail-queue` (`ntfy`). Set `MAIL_QUEUE_HOST` to override the default `myWaist` SSH target.

| Command | Action |
| :--- | :--- |
| `mail-later list` | List pending, failed, and recent sent emails on `waist` |
| `mail-later show <id>` | Inspect a queued/sent/failed `.eml` (and `.err` log if failed) |
| `mail-later cancel <id>` | Remove a pending scheduled email before it is dispatched |
| `mail-later enqueue [WHEN] < draft.eml` | Queue a raw RFC-2822 email directly from any shell |
| `mail-later provision` | Provision `GMAIL_APP_PASSWORD` to `/var/lib/mail-queue/smtp.pass` on `waist` (`0400 mail-queue`) |

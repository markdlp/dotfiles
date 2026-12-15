{ ... }:

{
  flake.modules.nixos.core-mail =
    { pkgs, ... }:
    let
      emailAddress = "delaportas.markos@gmail.com";
      queueDir = "/var/lib/mail-queue";

      # Fetch Gmail App Password without storing plaintext on disk:
      # 1. GNOME Keyring (`secret-tool`) when available and populated
      # 2. SecretSpec (`bw://`) from ~/dotfiles when Bitwarden session is unlocked
      aercGmailCred = pkgs.writeShellScriptBin "aerc-gmail-cred" ''
        set -euo pipefail

        if command -v ${pkgs.libsecret}/bin/secret-tool >/dev/null 2>&1; then
          pw="$(${pkgs.libsecret}/bin/secret-tool lookup service aerc user ${emailAddress} 2>/dev/null || true)"
          if [ -n "$pw" ]; then
            printf '%s\n' "$pw"
            exit 0
          fi
        fi

        err=""
        if [ -f "$HOME/dotfiles/secretspec.toml" ] && command -v secretspec >/dev/null 2>&1; then
          err_file="$(${pkgs.coreutils}/bin/mktemp)"
          trap 'rm -f "$err_file"' EXIT
          pw="$(secretspec get -f "$HOME/dotfiles/secretspec.toml" GMAIL_APP_PASSWORD 2>"$err_file" || true)"
          pw="$(printf '%s' "$pw" | ${pkgs.coreutils}/bin/tr -d ' \r\n')"
          if [ -n "$pw" ]; then
            printf '%s\n' "$pw"
            exit 0
          fi
          err="$(${pkgs.coreutils}/bin/cat "$err_file")"
        fi

        echo "Gmail App Password not found. Run 'aerc-store-cred' (GNOME Keyring) or unlock Bitwarden ('export BW_SESSION=\$(bw unlock --raw)')." >&2
        if [ -n "$err" ]; then
          printf '%s\n' "$err" >&2
        fi
        exit 1
      '';

      # Cache Gmail App Password in GNOME Keyring (`secret-tool`)
      aercStoreCred = pkgs.writeShellScriptBin "aerc-store-cred" ''
        set -euo pipefail

        pw=""
        if [ -n "''${BW_SESSION:-}" ] && [ -f "$HOME/dotfiles/secretspec.toml" ] && command -v secretspec >/dev/null 2>&1; then
          pw="$(secretspec get -f "$HOME/dotfiles/secretspec.toml" GMAIL_APP_PASSWORD 2>/dev/null || true)"
        fi

        if [ -z "$pw" ]; then
          read -r -s -p "Gmail App Password for ${emailAddress}: " pw
          echo
        fi

        pw="$(printf '%s' "$pw" | ${pkgs.coreutils}/bin/tr -d ' \r\n')"
        if [ -z "$pw" ]; then
          echo "Aborted: empty password." >&2
          exit 1
        fi

        printf '%s' "$pw" | ${pkgs.libsecret}/bin/secret-tool store \
          --label="aerc Gmail App Password (${emailAddress})" \
          service aerc \
          user ${emailAddress}

        echo "Stored Gmail App Password in GNOME Keyring for ${emailAddress}."
      '';

      # Client scheduler pushing `.eml` files to waist (`myWaist`) over SSH
      mailLater = pkgs.writeShellScriptBin "mail-later" ''
        set -euo pipefail

        MAIL_QUEUE_HOST="''${MAIL_QUEUE_HOST:-myWaist}"
        MAIL_QUEUE_DIR="${queueDir}"

        usage() {
          cat <<'EOF'
        Usage:
          mail-later enqueue [WHEN]   Read RFC-2822 email from stdin and queue on waist
          mail-later list             List pending, failed, and recent sent emails on waist
          mail-later show <id>        Show email headers/body (and error if failed)
          mail-later cancel <id>      Remove a pending scheduled email from waist
          mail-later provision        Provision Gmail App Password onto waist (0400 mail-queue)
        EOF
        }

        cmd_enqueue() {
          local cli_when="''${1:-}"
          local tmpfile
          tmpfile="$(${pkgs.coreutils}/bin/mktemp)"
          trap 'rm -f "$tmpfile"' EXIT

          ${pkgs.coreutils}/bin/cat > "$tmpfile"
          if [ ! -s "$tmpfile" ]; then
            echo "Error: empty email on stdin." >&2
            exit 1
          fi

          local hdr_when=""
          hdr_when="$(${pkgs.gnugrep}/bin/grep -im1 '^X-Send-At:' "$tmpfile" | ${pkgs.gnused}/bin/sed 's/^[Xx]-[Ss]end-[Aa]t:[[:space:]]*//' || true)"

          local when="''${cli_when:-$hdr_when}"
          local interactive=0
          if [ -z "$when" ] && [ -r /dev/tty ]; then
            interactive=1
            while true; do
              printf "Send at (e.g. 'tomorrow 09:00', '+2 hours', '2026-12-15 14:30'): " > /dev/tty
              IFS= read -r when < /dev/tty || exit 1
              if [ -n "$when" ] && epoch="$(${pkgs.coreutils}/bin/date -d "$when" +%s 2>/dev/null)"; then
                break
              fi
              echo "Could not parse date: '$when'. Try again." > /dev/tty
            done
          else
            if [ -z "$when" ]; then
              echo "Error: no send time provided (pass argument or X-Send-At header)." >&2
              exit 1
            fi
            if ! epoch="$(${pkgs.coreutils}/bin/date -d "$when" +%s 2>/dev/null)"; then
              echo "Error: invalid date expression '$when'." >&2
              exit 1
            fi
          fi

          local now
          now="$(${pkgs.coreutils}/bin/date +%s)"
          if (( epoch <= now )); then
            echo "Error: scheduled time ($when) is in the past." >&2
            exit 1
          fi

          # Strip scheduling header before delivering to msmtp
          ${pkgs.gnused}/bin/sed -i '/^[Xx]-[Ss]end-[Aa]t:/Id' "$tmpfile"

          local to_hdr subj_hdr formatted_time
          to_hdr="$(${pkgs.gnugrep}/bin/grep -im1 '^To:' "$tmpfile" | ${pkgs.gnused}/bin/sed 's/^[Tt][Oo]:[[:space:]]*//' || true)"
          subj_hdr="$(${pkgs.gnugrep}/bin/grep -im1 '^Subject:' "$tmpfile" | ${pkgs.gnused}/bin/sed 's/^[Ss][Uu][Bb][Jj][Ee][Cc][Tt]:[[:space:]]*//' || true)"
          formatted_time="$(${pkgs.coreutils}/bin/date -d "@$epoch" '+%Y-%m-%d %H:%M:%S %Z')"

          if [ -r /dev/tty ] && { [ "$interactive" -eq 1 ] || [ -z "$cli_when" ]; }; then
            {
              echo ""
              echo "Queue on $MAIL_QUEUE_HOST:"
              echo "  To:      ''${to_hdr:-<unknown>}"
              echo "  Subject: ''${subj_hdr:-<no subject>}"
              echo "  Send at: $formatted_time"
              printf "Confirm queueing? [y/N] "
            } > /dev/tty
            local confirm
            IFS= read -r confirm < /dev/tty || exit 1
            case "$confirm" in
              [yY]|[yY][eE][sS]) ;;
              *) echo "Cancelled." > /dev/tty; exit 1 ;;
            esac
          fi

          local id job_id
          id="$(${pkgs.coreutils}/bin/head -c 4 /dev/urandom | ${pkgs.coreutils}/bin/od -An -tx1 | ${pkgs.coreutils}/bin/tr -d ' \n')"
          job_id="''${epoch}_''${id}"

          ${pkgs.openssh}/bin/ssh "$MAIL_QUEUE_HOST" \
            "umask 007 && cat > '$MAIL_QUEUE_DIR/pending/$job_id.eml.tmp' && mv '$MAIL_QUEUE_DIR/pending/$job_id.eml.tmp' '$MAIL_QUEUE_DIR/pending/$job_id.eml'" \
            < "$tmpfile"

          echo "Queued $job_id for $formatted_time on $MAIL_QUEUE_HOST."
          echo "Cancel anytime with: mail-later cancel $job_id"
          if [ -r /dev/tty ]; then
            echo "If inside aerc compose review, press 'q' to close without sending immediately."
          fi
        }

        cmd_list() {
          ${pkgs.openssh}/bin/ssh "$MAIL_QUEUE_HOST" bash -s -- "$MAIL_QUEUE_DIR" <<'REMOTE'
        set -euo pipefail
        shopt -s nullglob
        qdir="$1"

        print_bucket() {
          local label="$1" dir="$2" limit="$3"
          echo "=== $label ==="
          local files=("$dir"/*.eml)
          if [ "''${#files[@]}" -eq 0 ]; then
            echo "  (none)"
            return
          fi
          local count=0 f base epoch id when to subj
          for f in "''${files[@]}"; do
            base="$(basename "$f" .eml)"
            epoch="''${base%%_*}"
            id="$base"
            when="$(date -d "@$epoch" '+%Y-%m-%d %H:%M %Z' 2>/dev/null || printf '%s' "$epoch")"
            to="$(grep -im1 '^To:' "$f" | sed 's/^[Tt][Oo]:[[:space:]]*//' || true)"
            subj="$(grep -im1 '^Subject:' "$f" | sed 's/^[Ss][Uu][Bb][Jj][Ee][Cc][Tt]:[[:space:]]*//' || true)"
            printf "  %-18s | %-22s | To: %-28s | %s\n" "$id" "$when" "''${to:-?}" "''${subj:-<no subject>}"
            count=$((count + 1))
            if [ "$limit" -gt 0 ] && [ "$count" -ge "$limit" ]; then
              break
            fi
          done
        }

        print_bucket "PENDING" "$qdir/pending" 0
        print_bucket "FAILED" "$qdir/failed" 0
        print_bucket "RECENT SENT" "$qdir/sent" 10
        REMOTE
        }

        cmd_show() {
          local target_id="''${1:-}"
          if [ -z "$target_id" ]; then
            echo "Usage: mail-later show <id>" >&2
            exit 1
          fi
          ${pkgs.openssh}/bin/ssh "$MAIL_QUEUE_HOST" bash -s -- "$MAIL_QUEUE_DIR" "$target_id" <<'REMOTE'
        set -euo pipefail
        qdir="$1"
        id="''${2%.eml}"
        for sub in pending failed sent processing; do
          if [ -f "$qdir/$sub/$id.eml" ]; then
            echo "=== $sub/$id.eml ==="
            cat "$qdir/$sub/$id.eml"
            if [ -f "$qdir/$sub/$id.eml.err" ]; then
              echo ""
              echo "=== error ==="
              cat "$qdir/$sub/$id.eml.err"
            fi
            exit 0
          fi
        done
        echo "Not found: $id" >&2
        exit 1
        REMOTE
        }

        cmd_cancel() {
          local target_id="''${1:-}"
          if [ -z "$target_id" ]; then
            echo "Usage: mail-later cancel <id>" >&2
            exit 1
          fi
          ${pkgs.openssh}/bin/ssh "$MAIL_QUEUE_HOST" bash -s -- "$MAIL_QUEUE_DIR" "$target_id" <<'REMOTE'
        set -euo pipefail
        qdir="$1"
        id="''${2%.eml}"
        target="$qdir/pending/$id.eml"
        if [ -f "$target" ]; then
          rm -f "$target"
          echo "Cancelled pending job: $id"
        else
          echo "Pending job not found (already sent or invalid ID): $id" >&2
          exit 1
        fi
        REMOTE
        }

        cmd_provision() {
          local pw=""
          if [ -f "$HOME/dotfiles/secretspec.toml" ] && command -v secretspec >/dev/null 2>&1; then
            pw="$(secretspec get -f "$HOME/dotfiles/secretspec.toml" GMAIL_APP_PASSWORD 2>/dev/null || true)"
          fi

          if [ -z "$pw" ]; then
            read -r -s -p "Gmail App Password for ${emailAddress}: " pw
            echo
          fi

          pw="$(printf '%s' "$pw" | ${pkgs.coreutils}/bin/tr -d ' \r\n')"
          if [ -z "$pw" ]; then
            echo "Aborted: empty password." >&2
            exit 1
          fi

          printf '%s\n' "$pw" | ${pkgs.openssh}/bin/ssh "$MAIL_QUEUE_HOST" \
            "sudo install -m 0400 -o mail-queue -g mail-queue /dev/stdin '$MAIL_QUEUE_DIR/smtp.pass'"
          echo "Provisioned $MAIL_QUEUE_DIR/smtp.pass on $MAIL_QUEUE_HOST (0400 mail-queue:mail-queue)."
        }

        subcmd="''${1:-}"
        case "$subcmd" in
          enqueue) shift; cmd_enqueue "$@" ;;
          list) cmd_list ;;
          show) shift; cmd_show "$@" ;;
          cancel) shift; cmd_cancel "$@" ;;
          provision) cmd_provision ;;
          -h|--help|"") usage; exit 0 ;;
          *) echo "Unknown subcommand: $subcmd" >&2; usage >&2; exit 1 ;;
        esac
      '';

      aercWrapped = pkgs.writeShellScriptBin "aerc" ''
        export PATH="${pkgs.w3m}/bin:$PATH"
        exec ${pkgs.aerc}/bin/aerc \
          --aerc-conf /etc/aerc/aerc.conf \
          --accounts-conf /etc/aerc/accounts.conf \
          --binds-conf /etc/aerc/binds.conf \
          "$@"
      '';
    in
    {
      # --- DECLARATIVE AERC CONFIGURATION ---
      # Safe to set unsafe-accounts-conf because /etc/aerc/accounts.conf contains
      # zero plaintext passwords (only dynamic `cred-cmd` wrappers).
      environment.etc."aerc/aerc.conf".text = ''
        [general]
        unsafe-accounts-conf = true

        [ui]
        threading-enabled = true
        mouse-enabled = true

        [compose]
        editor = micro
        header-layout = To|From,Subject,Cc|Bcc,X-Send-At

        [filters]
        text/plain = colorize
        text/html = ! ${pkgs.w3m}/bin/w3m -I UTF-8 -T text/html -dump -cols $COLUMNS
      '';

      environment.etc."aerc/accounts.conf".text = ''
        [Gmail]
        source = imaps://delaportas.markos%40gmail.com@imap.gmail.com:993
        source-cred-cmd = ${aercGmailCred}/bin/aerc-gmail-cred
        outgoing = smtps://delaportas.markos%40gmail.com@smtp.gmail.com:465
        outgoing-cred-cmd = ${aercGmailCred}/bin/aerc-gmail-cred
        default = INBOX
        from = Markos Delaportas <${emailAddress}>
        # Gmail SMTP automatically records sent mail in [Gmail]/Sent Mail
        copy-to =
        archive = [Gmail]/All Mail
        postpone = [Gmail]/Drafts
        folders-sort = INBOX,[Gmail]/Sent Mail,[Gmail]/Drafts,[Gmail]/All Mail,[Gmail]/Trash
      '';

      environment.etc."aerc/binds.conf".text = ''
        # Merged on top of built-in defaults (y=send, q=close, e=edit, p=postpone remain active)
        [compose::review]
        L = :pipe -m ${mailLater}/bin/mail-later enqueue<Enter>
      '';

      environment.systemPackages = [
        aercWrapped
        aercGmailCred
        aercStoreCred
        mailLater
        pkgs.w3m
        pkgs.libsecret
      ];
    };
}

{ ... }:

{
  flake.modules.nixos.services-mail-queue =
    { pkgs, ... }:
    let
      queueDir = "/var/lib/mail-queue";
      msmtpConf = "/etc/mail-queue/msmtprc";
      ntfyUrl = "http://127.0.0.1:2586/mail-queue";

      dispatchScript = pkgs.writeShellScript "mail-queue-dispatch" ''
        set -euo pipefail
        shopt -s nullglob

        PENDING="${queueDir}/pending"
        PROCESSING="${queueDir}/processing"
        SENT="${queueDir}/sent"
        FAILED="${queueDir}/failed"
        PASS_FILE="${queueDir}/smtp.pass"

        pending_files=("$PENDING"/*.eml)
        if [ "''${#pending_files[@]}" -eq 0 ]; then
          exit 0
        fi

        if [ ! -r "$PASS_FILE" ]; then
          echo "Missing $PASS_FILE; run 'mail-later provision' from body/wsl to provision SMTP credentials." >&2
          exit 0
        fi

        now="$(${pkgs.coreutils}/bin/date +%s)"

        for file in "''${pending_files[@]}"; do
          base="$(${pkgs.coreutils}/bin/basename "$file")"
          due="''${base%%_*}"

          if ! [[ "$due" =~ ^[0-9]+$ ]]; then
            echo "Skipping malformed queue entry: $base" >&2
            continue
          fi

          if (( due > now )); then
            continue
          fi

          proc_file="$PROCESSING/$base"
          err_file="$PROCESSING/$base.err"

          if ! ${pkgs.coreutils}/bin/mv "$file" "$proc_file"; then
            continue
          fi

          to_hdr="$(${pkgs.gnugrep}/bin/grep -im1 '^To:' "$proc_file" | ${pkgs.gnused}/bin/sed 's/^[Tt][Oo]:[[:space:]]*//' || true)"
          subj_hdr="$(${pkgs.gnugrep}/bin/grep -im1 '^Subject:' "$proc_file" | ${pkgs.gnused}/bin/sed 's/^[Ss][Uu][Bb][Jj][Ee][Cc][Tt]:[[:space:]]*//' || true)"
          to_hdr="''${to_hdr:-<unknown>}"
          subj_hdr="''${subj_hdr:-<no subject>}"

          if ${pkgs.msmtp}/bin/msmtp -C ${msmtpConf} -t < "$proc_file" 2> "$err_file"; then
            ${pkgs.coreutils}/bin/rm -f "$err_file"
            ${pkgs.coreutils}/bin/mv "$proc_file" "$SENT/$base"
            ${pkgs.curl}/bin/curl -fsS --max-time 5 \
              -H "Title: Scheduled Email Sent" \
              -H "Tags: email,white_check_mark" \
              -d "To: $to_hdr"$'\n'"Subject: $subj_hdr" \
              "${ntfyUrl}" >/dev/null 2>&1 || true
          else
            ${pkgs.coreutils}/bin/mv "$proc_file" "$FAILED/$base"
            if [ -f "$err_file" ]; then
              ${pkgs.coreutils}/bin/mv "$err_file" "$FAILED/$base.err"
              err_tail="$(${pkgs.coreutils}/bin/tail -n 3 "$FAILED/$base.err" || true)"
            else
              err_tail="msmtp exited non-zero"
            fi
            ${pkgs.curl}/bin/curl -fsS --max-time 5 \
              -H "Title: Scheduled Email Failed" \
              -H "Priority: high" \
              -H "Tags: warning,email" \
              -d "To: $to_hdr"$'\n'"Subject: $subj_hdr"$'\n'"Error: ''${err_tail:-unknown error}" \
              "${ntfyUrl}" >/dev/null 2>&1 || true
          fi
        done
      '';
    in
    {
      # --- DEDICATED SERVICE USER & QUEUE GROUP ---
      users.groups.mail-queue = { };

      users.users.mail-queue = {
        isSystemUser = true;
        group = "mail-queue";
        home = queueDir;
      };

      # Allow `mark` to enqueue/list/cancel pending `.eml` files over SSH without `sudo`,
      # while keeping `smtp.pass` strictly `0400 mail-queue:mail-queue`.
      users.users.mark.extraGroups = [ "mail-queue" ];

      # --- QUEUE DIRECTORIES ---
      systemd.tmpfiles.rules = [
        "d ${queueDir} 0750 mail-queue mail-queue -"
        "d ${queueDir}/pending 2770 mail-queue mail-queue -"
        "d ${queueDir}/processing 0750 mail-queue mail-queue -"
        "d ${queueDir}/sent 2750 mail-queue mail-queue -"
        "d ${queueDir}/failed 2750 mail-queue mail-queue -"
      ];

      # --- MSMTP CONFIGURATION FOR GMAIL RELAY ---
      environment.etc."mail-queue/msmtprc".text = ''
        defaults
        auth on
        tls on
        tls_starttls on
        tls_trust_file /etc/ssl/certs/ca-certificates.crt
        logfile -

        account gmail
        host smtp.gmail.com
        port 587
        user delaportas.markos@gmail.com
        from delaportas.markos@gmail.com
        passwordeval ${pkgs.coreutils}/bin/cat ${queueDir}/smtp.pass

        account default : gmail
      '';

      environment.systemPackages = [
        pkgs.msmtp
      ];

      # --- HARDENED 1-MINUTE SCHEDULED DISPATCHER ---
      systemd.services.mail-queue-dispatch = {
        description = "Dispatch due scheduled emails from ${queueDir}/pending via msmtp";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          User = "mail-queue";
          Group = "mail-queue";
          ExecStart = dispatchScript;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
          ReadWritePaths = [ queueDir ];
        };
      };

      systemd.timers.mail-queue-dispatch = {
        description = "Poll scheduled email queue every minute";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "1min";
          OnUnitActiveSec = "1min";
          AccuracySec = "15s";
          Unit = "mail-queue-dispatch.service";
        };
      };
    };
}

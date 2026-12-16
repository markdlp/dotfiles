{ ... }:

{
  flake.modules.nixos.services-marimo =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      proxyPort = 2718;
      backendPort = 12718;
      idleTimeout = "30m";

      # Curated Python environment for waist (aarch64-linux):
      # - numpy & scipy link against OpenBLAS (NEON-accelerated BLAS/LAPACK) by default in nixpkgs
      # - pyrtlsdr interfaces with RTL2832U USB dongles via librtlsdr
      marimoEnv = pkgs.python3.withPackages (
        ps: with ps; [
          marimo
          numpy
          scipy
          pyrtlsdr
          matplotlib
          altair
          pandas
          httpx
          psycopg
          sqlglot
        ]
      );

      waitScript = pkgs.writeShellScript "marimo-wait" ''
        for _ in $(${pkgs.coreutils}/bin/seq 1 60); do
          if ${lib.getExe pkgs.curl} -sf --max-time 2 http://127.0.0.1:${toString backendPort}/health >/dev/null; then
            exit 0
          fi
          ${pkgs.coreutils}/bin/sleep 0.5
        done
        exit 1
      '';
    in
    {
      # --- RTL-SDR HARDWARE ACCESS (UDEV RULES, PLUGDEV GROUP, DVB BLACKLIST) ---
      hardware.rtl-sdr.enable = true;

      environment.systemPackages = [
        pkgs.rtl-sdr
      ];

      # --- MARIMO REACTIVE NOTEBOOK SERVER (ON-DEMAND VIA SOCKET PROXY) ---
      users.users.marimo = {
        isSystemUser = true;
        group = "marimo";
        extraGroups = [ "plugdev" ];
      };
      users.groups.marimo = { };

      # Grant mark direct SSH/Git access to /mnt/data/marimo/notebooks and RTL-SDR CLI utilities
      users.users.mark.extraGroups = [
        "marimo"
        "plugdev"
      ];

      # Token password decrypted at runtime by sops-nix (add `marimo_token_password` to waist/secrets.yaml)
      sops.secrets.marimo_token_password = {
        owner = "marimo";
        group = "marimo";
        mode = "0400";
      };

      systemd.tmpfiles.rules = [
        "d /mnt/data/marimo 0750 marimo marimo -"
        "d /mnt/data/marimo/notebooks 2770 marimo marimo -"
        "d /mnt/data/marimo/.config 0750 marimo marimo -"
        "d /mnt/data/marimo/.cache 0750 marimo marimo -"
        "d /mnt/data/marimo/.cache/matplotlib 0750 marimo marimo -"
      ];

      systemd.services.marimo = {
        description = "Marimo Reactive Python Notebook Server";
        wantedBy = [ ];
        after = [ "network-online.target" ];
        unitConfig = {
          RequiresMountsFor = "/mnt/data";
          StopWhenUnneeded = true;
        };

        serviceConfig = {
          Type = "simple";
          User = "marimo";
          Group = "marimo";
          UMask = "0007";
          WorkingDirectory = "/mnt/data/marimo/notebooks";

          Environment = [
            "HOME=/mnt/data/marimo"
            "XDG_CONFIG_HOME=/mnt/data/marimo/.config"
            "XDG_CACHE_HOME=/mnt/data/marimo/.cache"
            "MPLBACKEND=Agg"
            "MPLCONFIGDIR=/mnt/data/marimo/.cache/matplotlib"
            "OPENBLAS_NUM_THREADS=2"
            "LD_LIBRARY_PATH=${lib.makeLibraryPath [ pkgs.rtl-sdr ]}"
          ];

          ExecStart = lib.concatStringsSep " " [
            "${marimoEnv}/bin/marimo"
            "edit"
            "/mnt/data/marimo/notebooks"
            "--headless"
            "--host"
            "127.0.0.1"
            "--port"
            (toString backendPort)
            "--token"
            "--token-password-file"
            config.sops.secrets.marimo_token_password.path
            "--allow-origins"
            "http://${config.networking.hostName}.local:${toString proxyPort}"
            "--allow-origins"
            "http://127.0.0.1:${toString proxyPort}"
          ];

          ExecStartPost = "+${waitScript}";
          TimeoutStartSec = "60s";

          # Hardening & resource caps (USB char devices allowed for RTL-SDR via plugdev udev rules)
          ProtectSystem = "strict";
          ReadWritePaths = [ "/mnt/data/marimo" ];
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
          CapabilityBoundingSet = "";
          DevicePolicy = "closed";
          DeviceAllow = [ "char-usb_device rwm" ];
          MemoryHigh = "512M";
          MemoryMax = "768M";
        };
      };

      systemd.sockets.marimo-proxy = {
        description = "On-demand socket proxy for Marimo";
        wantedBy = [ "sockets.target" ];
        listenStreams = [ "0.0.0.0:${toString proxyPort}" ];
      };

      systemd.services.marimo-proxy = {
        description = "Socket proxy for Marimo (auto-sleeps after ${idleTimeout} idle)";
        requires = [
          "marimo.service"
          "marimo-proxy.socket"
        ];
        after = [
          "marimo.service"
          "marimo-proxy.socket"
        ];
        serviceConfig = {
          ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=${idleTimeout} 127.0.0.1:${toString backendPort}";
          PrivateTmp = true;
        };
      };

      networking.firewall.allowedTCPPorts = [ proxyPort ];
    };
}

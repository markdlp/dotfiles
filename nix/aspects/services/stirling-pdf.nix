{ inputs, ... }:

{
  flake.modules.nixos.services-stirling-pdf =
    { lib, pkgs, ... }:
    let
      pkgsStable = inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system};
      waitScript = pkgs.writeShellScript "stirling-pdf-wait" ''
        for _ in $(${pkgs.coreutils}/bin/seq 1 120); do
          if ${lib.getExe pkgs.curl} -sf --max-time 2 http://127.0.0.1:18080/api/v1/info/status >/dev/null; then
            exit 0
          fi
          ${pkgs.coreutils}/bin/sleep 1
        done
        exit 1
      '';
    in
    {
      # --- STIRLING-PDF (ON-DEMAND VIA SOCKET PROXY) ---
      users.users.stirling-pdf = {
        isSystemUser = true;
        group = "stirling-pdf";
      };
      users.groups.stirling-pdf = { };

      systemd.tmpfiles.rules = [
        "d /mnt/data/stirling-pdf 0750 stirling-pdf stirling-pdf -"
        "d /mnt/data/stirling-pdf/configs 0750 stirling-pdf stirling-pdf -"
        "d /mnt/data/stirling-pdf/pipeline 0750 stirling-pdf stirling-pdf -"
        "d /mnt/data/stirling-pdf/tessdata 0755 stirling-pdf stirling-pdf -"
      ];

      services.stirling-pdf = {
        enable = true;
        package = pkgs.stirling-pdf-free;
        environment = {
          SERVER_PORT = 18080;
          SERVER_ADDRESS = "127.0.0.1";
          SECURITY_ENABLELOGIN = false;
          LANGS = "en_GB";
        };
      };

      systemd.services.stirling-pdf = {
        wantedBy = lib.mkForce [ ];
        path = lib.mkForce (
          with pkgs;
          [
            which
            unpaper
            pkgsStable.libreoffice
            qpdf
            ocrmypdf
            poppler-utils
            pkgsStable.unoconv
            pngquant
            tesseract
            (python3.withPackages (
              p: with p; [
                weasyprint
                opencv-python-headless
              ]
            ))
            ghostscript_headless
          ]
        );
        unitConfig = {
          RequiresMountsFor = "/mnt/data";
          StopWhenUnneeded = true;
        };
        serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "stirling-pdf";
          Group = "stirling-pdf";
          StateDirectory = lib.mkForce [ ];
          WorkingDirectory = lib.mkForce "/mnt/data/stirling-pdf";
          ReadWritePaths = [ "/mnt/data/stirling-pdf" ];
          BindReadOnlyPaths = lib.mkForce [ "/mnt/data/stirling-pdf/tessdata:/usr/share/tessdata" ];
          Environment = lib.mkForce [
            "HOME=/mnt/data/stirling-pdf"
            "JDK_JAVA_OPTIONS=-Xmx512m -Djpdfium.native.cacheDir=%t/stirling-pdf/jpdfium"
          ];
          ExecStartPost = "+${waitScript}";
          TimeoutStartSec = "150s";
          MemoryHigh = "640M";
          MemoryMax = "900M";
        };
      };

      systemd.sockets.stirling-pdf-proxy = {
        description = "On-demand socket proxy for Stirling-PDF";
        wantedBy = [ "sockets.target" ];
        listenStreams = [ "0.0.0.0:8080" ];
      };

      systemd.services.stirling-pdf-proxy = {
        description = "Socket proxy for Stirling-PDF (auto-sleeps after 15m idle)";
        requires = [
          "stirling-pdf.service"
          "stirling-pdf-proxy.socket"
        ];
        after = [
          "stirling-pdf.service"
          "stirling-pdf-proxy.socket"
        ];
        serviceConfig = {
          ExecStart = "${pkgs.systemd}/lib/systemd/systemd-socket-proxyd --exit-idle-time=15m 127.0.0.1:18080";
          PrivateTmp = true;
        };
      };

      networking.firewall.allowedTCPPorts = [ 8080 ];
    };
}

{ ... }:

{
  flake.modules.nixos.services-futo-notes =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      futoNotesServer = pkgs.callPackage ../../pkgs/futo-notes-server/package.nix { };
    in
    {
      # --- FUTO NOTES SELF-HOSTED E2EE SYNC SERVER ---
      users.users.futo_notes = {
        isSystemUser = true;
        group = "futo_notes";
      };
      users.groups.futo_notes = { };

      # Shared PostgreSQL 16 database with peer auth over local Unix socket
      services.postgresql = {
        ensureDatabases = [ "futo_notes" ];
        ensureUsers = [
          {
            name = "futo_notes";
            ensureDBOwnership = true;
          }
        ];
      };

      # Sync password decrypted at runtime by sops-nix
      # (add `futo_notes_password` to nix/hosts/waist/secrets.yaml)
      sops.secrets.futo_notes_password = { };

      sops.templates."futo-notes.env" = {
        owner = "futo_notes";
        group = "futo_notes";
        mode = "0400";
        content = ''
          FUTO_NOTES_PASSWORD=${config.sops.placeholder.futo_notes_password}
        '';
      };

      systemd.tmpfiles.rules = [
        "d /mnt/data/futo-notes 0750 futo_notes futo_notes -"
        "d /mnt/data/futo-notes/blobs 0750 futo_notes futo_notes -"
      ];

      systemd.services.futo-notes = {
        description = "FUTO Notes Self-Hosted Sync Server";
        after = [
          "network-online.target"
          "postgresql.service"
          "postgresql.target"
        ];
        requires = [ "postgresql.service" ];
        wants = [
          "network-online.target"
          "postgresql.target"
        ];
        wantedBy = [ "multi-user.target" ];
        unitConfig.RequiresMountsFor = "/mnt/data";

        serviceConfig = {
          Type = "simple";
          User = "futo_notes";
          Group = "futo_notes";
          WorkingDirectory = "/mnt/data/futo-notes";
          EnvironmentFile = config.sops.templates."futo-notes.env".path;
          Environment = [
            "PORT=3005"
            "AUTH_MODE=password"
            "COOKIE_SECURE=false"
            "DATABASE_URL=postgres://futo_notes@/futo_notes?host=/run/postgresql"
            "BLOB_DIR=/mnt/data/futo-notes/blobs"
            "BLOB_GC_ENABLED=true"
            "DB_POOL_MAX=5"
            "LOG_LEVEL=info"
            "LOG_FORMAT=pretty"
          ];
          ExecStart = lib.getExe futoNotesServer;
          Restart = "on-failure";
          RestartSec = 5;

          # Hardening & resource caps
          ProtectSystem = "strict";
          ReadWritePaths = [ "/mnt/data/futo-notes" ];
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          NoNewPrivileges = true;
          CapabilityBoundingSet = "";
          MemoryHigh = "128M";
          MemoryMax = "256M";
        };
      };

      networking.firewall.allowedTCPPorts = [ 3005 ];
    };
}

{ ... }:

{
  flake.modules.nixos.services-openbooks =
    { lib, pkgs, ... }:
    {
      # --- OPENBOOKS EBOOK SERVER ---
      users.users.openbooks = {
        isSystemUser = true;
        group = "openbooks";
      };
      users.groups.openbooks = { };

      systemd.tmpfiles.rules = [
        "d /mnt/data/openbooks 0750 openbooks openbooks -"
        "d /mnt/data/openbooks/books 0750 openbooks openbooks -"
      ];

      systemd.services.openbooks = {
        description = "OpenBooks eBook Search and Download Server";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        unitConfig.RequiresMountsFor = "/mnt/data";

        serviceConfig = {
          Type = "simple";
          User = "openbooks";
          Group = "openbooks";
          ExecStart = "${lib.getExe pkgs.openbooks} server --name mark --port 8090 --dir /mnt/data/openbooks --persist";
          Restart = "on-failure";
          RestartSec = 5;

          # Hardening & resource caps
          ProtectSystem = "strict";
          ReadWritePaths = [ "/mnt/data/openbooks" ];
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          NoNewPrivileges = true;
          CapabilityBoundingSet = "";
          MemoryHigh = "128M";
          MemoryMax = "256M";
        };
      };

      networking.firewall.allowedTCPPorts = [ 8090 ];
    };
}

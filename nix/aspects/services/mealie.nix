{ ... }:

{
  flake.modules.nixos.services-mealie =
    { lib, ... }:
    {
      # --- MEALIE RECIPE MANAGER ---
      users.users.mealie = {
        isSystemUser = true;
        group = "mealie";
      };
      users.groups.mealie = { };

      systemd.tmpfiles.rules = [
        "d /mnt/data/mealie 0750 mealie mealie -"
      ];

      services.mealie = {
        enable = true;
        listenAddress = "0.0.0.0";
        port = 9925;
        openFirewall = true;
        database.createLocally = false;
        settings = {
          TZ = "Europe/Athens";
          ALLOW_SIGNUP = true;
          BASE_URL = "http://waist.local:9925";
          DATA_DIR = "/mnt/data/mealie";
        };
      };

      systemd.services.mealie = {
        unitConfig.RequiresMountsFor = "/mnt/data";
        serviceConfig = {
          DynamicUser = lib.mkForce false;
          User = "mealie";
          Group = "mealie";
          StateDirectory = lib.mkForce [ ];
          ProtectSystem = "strict";
          ReadWritePaths = [ "/mnt/data/mealie" ];
          ProtectHome = true;
          PrivateTmp = true;
          NoNewPrivileges = true;
          MemoryHigh = "300M";
          MemoryMax = "512M";
        };
      };
    };
}

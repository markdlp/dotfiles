{ ... }:

{
  flake.modules.nixos.services-actual =
    { lib, ... }:
    {
      # --- ACTUAL BUDGET SERVER ---
      users.users.actual = {
        isSystemUser = true;
        group = "actual";
      };
      users.groups.actual = { };

      systemd.tmpfiles.rules = [
        "d /mnt/data/actual 0750 actual actual -"
        "d /mnt/data/actual/server-files 0750 actual actual -"
        "d /mnt/data/actual/user-files 0750 actual actual -"
      ];

      services.actual = {
        enable = true;
        openFirewall = true;
        user = "actual";
        group = "actual";
        settings = {
          hostname = "::";
          port = 5006;
          dataDir = "/mnt/data/actual";
          https = {
            key = "/mnt/data/actual/selfhost.key";
            cert = "/mnt/data/actual/selfhost.crt";
          };
          upload.fileSizeLimitMB = 20;
        };
      };

      systemd.services.actual = {
        unitConfig.RequiresMountsFor = "/mnt/data";
        serviceConfig = {
          StateDirectory = lib.mkForce [ ];
          MemoryHigh = "192M";
          MemoryMax = "384M";
        };
      };
    };
}

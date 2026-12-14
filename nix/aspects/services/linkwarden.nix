{ inputs, ... }:

{
  flake.modules.nixos.services-linkwarden =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      linkwardenPkg = pkgs.callPackage ../../packages/linkwarden.nix {
        nixpkgsUnstableSrc = inputs.nixpkgs-unstable;
      };
    in
    {
      # --- LINKWARDEN BOOKMARK ARCHIVER ---
      sops.secrets.linkwarden_nextauth_secret = {
        owner = "linkwarden";
        group = "linkwarden";
        mode = "0400";
      };

      systemd.tmpfiles.rules = [
        "d /mnt/data/linkwarden 0750 linkwarden linkwarden -"
        "d /mnt/data/linkwarden/data 0750 linkwarden linkwarden -"
        "d /mnt/data/linkwarden/cache 0750 linkwarden linkwarden -"
      ];

      services.linkwarden = {
        enable = true;
        package = linkwardenPkg;
        host = "0.0.0.0";
        port = 3000;
        openFirewall = true;
        storageLocation = "/mnt/data/linkwarden/data";
        cacheLocation = "/mnt/data/linkwarden/cache";
        database.createLocally = true;
        secretFiles.NEXTAUTH_SECRET = config.sops.secrets.linkwarden_nextauth_secret.path;
        environment = {
          NEXTAUTH_URL = "http://waist.local:3000/api/v1/auth";
          MAX_WORKERS = "1";
        };
      };

      systemd.services.linkwarden = {
        unitConfig.RequiresMountsFor = "/mnt/data";
        serviceConfig = {
          StateDirectory = lib.mkForce [ ];
          CacheDirectory = lib.mkForce [ ];
          MemoryHigh = "512M";
          MemoryMax = "768M";
        };
      };

      systemd.services.linkwarden-worker = {
        unitConfig.RequiresMountsFor = "/mnt/data";
        serviceConfig = {
          StateDirectory = lib.mkForce [ ];
          CacheDirectory = lib.mkForce [ ];
          MemoryHigh = "640M";
          MemoryMax = "1024M";
        };
      };
    };
}

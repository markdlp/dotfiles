{ ... }:

{
  flake.modules.nixos.services-postgresql =
    { pkgs, ... }:
    {
      # --- SHARED POSTGRESQL 16 ---
      services.postgresql = {
        enable = true;
        package = pkgs.postgresql_16;
        dataDir = "/mnt/data/postgresql/16";
        settings = {
          shared_buffers = "128MB";
          work_mem = "4MB";
          maintenance_work_mem = "32MB";
          effective_cache_size = "512MB";
          max_connections = 40;
          checkpoint_completion_target = 0.9;
          wal_compression = "on";
        };
      };

      systemd.tmpfiles.rules = [
        "d /mnt/data/postgresql 0750 postgres postgres -"
        "d /mnt/data/postgresql/16 0700 postgres postgres -"
      ];

      systemd.services.postgresql = {
        serviceConfig = {
          MemoryHigh = "256M";
          MemoryMax = "384M";
        };
      };
    };
}

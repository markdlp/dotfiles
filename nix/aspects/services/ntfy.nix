{ ... }:

{
  flake.modules.nixos.services-ntfy =
    { config, ... }:
    let
      port = 2586;
    in
    {
      # --- NTFY PUSH NOTIFICATION SERVER ---
      services.ntfy-sh = {
        enable = true;

        settings = {
          base-url = "http://${config.networking.hostName}.local:${toString port}";
          listen-http = ":${toString port}";
          behind-proxy = false;

          # Frictionless LAN publishing & subscribing (no login required on local topics)
          auth-default-access = "read-write";

          # Persistent SQLite message cache (batches writes to minimize RPi SD card wear)
          cache-file = "/var/lib/ntfy-sh/cache.db";
          cache-duration = "48h";
          cache-batch-size = 10;
          cache-batch-timeout = "1s";

          # Local attachment storage (capped to protect SD card capacity)
          attachment-cache-dir = "/var/lib/ntfy-sh/attachments";
          attachment-file-size-limit = "15M";
          attachment-total-size-limit = "512M";
          attachment-expiry-duration = "24h";

          # Optional: uncomment if iOS devices on the LAN need background APNs wakeups
          # (forwards only hashed topic/message poll signals, never message contents)
          # upstream-base-url = "https://ntfy.sh";
        };
      };

      # Expose ntfy CLI (`ntfy publish`, `ntfy subscribe`) on the host shell
      environment.systemPackages = [
        config.services.ntfy-sh.package
      ];

      # Allow LAN clients and local Docker bridge containers to reach ntfy
      networking.firewall.allowedTCPPorts = [ port ];
    };
}

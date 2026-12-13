{ ... }:

{
  flake.modules.nixos.services-geoserver =
    { lib, ... }:
    let
      port = 8080;
    in
    {
      # --- GEOSERVER (ON-DEMAND GEOSPATIAL SERVER) ---
      services.geoserver = {
        enable = true;
        # Cap JVM memory for Raspberry Pi 4 stability
        jvmOpts = [
          "-Xms256m"
          "-Xmx1g"
          "-Djava.awt.headless=true"
        ];
      };

      # Keep GeoServer stopped at boot to preserve Pi RAM;
      # start manually when needed: `sudo systemctl start geoserver`
      systemd.services.geoserver.wantedBy = lib.mkForce [ ];

      # Allow LAN clients (e.g. JOSM / QGIS on body) to reach GeoServer when started
      networking.firewall.allowedTCPPorts = [ port ];
    };
}

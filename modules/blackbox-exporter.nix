{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.blackbox-exporter = {
    config,
    lib,
    pkgs,
    ...
  }: let
    exporter = "${config.networking.hostName}:${toString ports.exporters.blackbox}";
  in {
    services.prometheus.exporters.blackbox = {
      enable = true;
      port = ports.exporters.blackbox;
      # Scraped from another host over the tailnet; the LAN is untrusted
      # (modules/networking.nix), so only tailscale0 can reach it.
      listenAddress = "0.0.0.0";
      configFile = pkgs.writeText "blackbox.yml" ''
        modules:
          http_2xx:
            prober: http
            timeout: 10s
            http:
              method: GET
              follow_redirects: true
              preferred_ip_protocol: ip4
          icmp:
            prober: icmp
            timeout: 5s
            icmp:
              preferred_ip_protocol: ip4
      '';
    };

    monitoring.scrapeConfigs = [
      {
        job_name = "blackbox-exporter";
        static_configs = [
          {
            targets = [exporter];
          }
        ];
      }
      {
        job_name = "blackbox-http";
        scrape_interval = "60s";
        scrape_timeout = "15s";
        metrics_path = "/probe";
        params.module = ["http_2xx"];
        # Each host probes its own targets with its own exporter, so loopback
        # services are reachable. Hosts' jobs merge into one (prometheus.nix),
        # keeping only the first relabel_configs, so the exporter travels with
        # each target rather than in the relabel replacement.
        static_configs =
          lib.mapAttrsToList (name: url: {
            targets = [url];
            labels = {
              # Prometheus only derives instance from __address__ when nothing
              # else has set it, so this survives the rewrite below.
              instance = name;
              __exporter = exporter;
            };
          })
          config.monitoring.probeTargets;
        relabel_configs = [
          {
            source_labels = ["__address__"];
            target_label = "__param_target";
          }
          # instance is the service name now, so keep the probed URL as its own
          # label — alerts still need to name the endpoint that failed. Has to
          # come before __address__ is rewritten to the exporter.
          {
            source_labels = ["__address__"];
            target_label = "target";
          }
          {
            source_labels = ["__exporter"];
            target_label = "__address__";
          }
        ];
      }
    ];

    monitoring.dashboards.blackbox-http = ./dashboards/blackbox-http.json;
  };
}

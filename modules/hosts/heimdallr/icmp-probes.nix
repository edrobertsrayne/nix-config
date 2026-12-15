{inputs, ...}: let
  inherit (inputs.self.settings) ports network;
in {
  # Not monitoring.probeTargets: that option is HTTP-only and feeds ProbeFailed.
  # Router vs. the two public resolvers separates a LAN fault from an ISP one.
  # Run from heimdallr so they keep running when thor is down.
  flake.modules.nixos.heimdallr = {
    config,
    lib,
    ...
  }: let
    exporter = "${config.networking.hostName}:${toString ports.exporters.blackbox}";
  in {
    monitoring.scrapeConfigs = [
      {
        job_name = "blackbox-icmp";
        scrape_interval = "30s";
        scrape_timeout = "10s";
        metrics_path = "/probe";
        params.module = ["icmp"];
        static_configs =
          lib.mapAttrsToList (name: ip: {
            targets = [ip];
            labels.instance = name;
          }) {
            Router = network.gateway;
            Cloudflare = "1.1.1.1";
            Google = "8.8.8.8";
          };
        relabel_configs = [
          {
            source_labels = ["__address__"];
            target_label = "__param_target";
          }
          {
            source_labels = ["__address__"];
            target_label = "target";
          }
          {
            target_label = "__address__";
            replacement = exporter;
          }
        ];
      }
    ];
  };
}

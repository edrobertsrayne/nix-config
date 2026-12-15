{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.prometheus = {lib, ...}: let
    # Every host declares its own jobs (monitoring.scrapeConfigs) with itself
    # as the target. Hosts sharing a job name become one job with a target
    # each, so dashboards see node-exporter once, not once per host.
    jobs = lib.concatMap (c: c.monitoring.scrapeConfigs) inputs.self.lib.hostConfigs;
    merged =
      lib.mapAttrsToList
      (_: group: lib.head group // {static_configs = lib.concatMap (j: j.static_configs) group;})
      (lib.groupBy (j: j.job_name) jobs);
  in {
    services.prometheus = {
      enable = true;
      port = ports.prometheus;
      stateDir = "prometheus";
      globalConfig = {
        scrape_interval = "15s";
        evaluation_interval = "15s";
      };
      retentionTime = "30d";
      scrapeConfigs =
        [
          {
            job_name = "prometheus";
            static_configs = [
              {
                targets = ["127.0.0.1:${toString ports.prometheus}"];
              }
            ];
          }
        ]
        ++ merged;
      alertmanagers = [];
    };

    tailnet.services.prometheus."https:443" = "http://127.0.0.1:${toString ports.prometheus}";

    services.grafana.provision.datasources.settings = {
      deleteDatasources = [
        {
          name = "Prometheus";
          orgId = 1;
        }
      ];

      datasources = [
        {
          name = "Prometheus";
          uid = "prometheus";
          type = "prometheus";
          access = "proxy";
          url = "http://127.0.0.1:${toString ports.prometheus}";
          isDefault = true;
        }
      ];
    };

    environment.persistence."/persist".directories = ["/var/lib/prometheus"];
  };
}

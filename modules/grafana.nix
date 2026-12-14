{inputs, ...}: let
  inherit (inputs.self.settings) server ports hosts;
in {
  # thor-side vhost; Grafana runs on heimdallr.
  flake.modules.nixos.grafana-proxy = inputs.self.lib.mkProxiedService {
    name = "Grafana";
    subdomain = "grafana";
    port = ports.grafana;
    group = "Infrastructure";
    description = "Metrics dashboard";
    icon = "grafana.png";
    probePath = "/api/health";
    host = hosts.heimdallr.tailnetName;
  };

  flake.modules.nixos.grafana = {
    config,
    lib,
    pkgs,
    ...
  }: {
    age.secrets.grafana = {
      file = ../secrets/grafana.age;
      owner = "grafana";
      group = "grafana";
    };

    services = {
      grafana = {
        enable = true;
        settings = {
          server = {
            # Reached by thor's nginx over the tailnet; the LAN is untrusted
            # (modules/networking.nix), so only tailscale0 can reach it.
            http_addr = "0.0.0.0";
            http_port = ports.grafana;
            domain = "grafana.${server.domain}";
            root_url = "https://grafana.${server.domain}";
          };
          security.secret_key = "$__file{${config.age.secrets.grafana.path}}";
          analytics.reporting_enabled = false;
        };
        provision = {
          enable = true;
          # Datasources are declared by the aspect that runs the thing queried,
          # as plain listOf definitions that concatenate. uids are pinned so
          # dashboard JSON can reference them by a name we control. Each
          # datasource pairs with a deleteDatasources entry for its own name:
          # Grafana looks datasources up by uid, so pinning a uid onto one
          # created with a generated uid fails with "data source not found",
          # aborting provisioning and crash-looping the service.

          # Dashboards are contributed by the module owning the metrics they
          # display (monitoring.dashboards, from every host) and are read-only in the browser:
          # edits go through the repo. Vendored community dashboards:
          # README.md#monitoring.
          dashboards.settings.providers = [
            {
              name = "home-server";
              type = "file";
              folder = "Home Server";
              allowUiUpdates = false;
              disableDeletion = true;
              options.path = pkgs.linkFarm "grafana-dashboards" (
                lib.mapAttrsToList (name: path: {
                  name = "${name}.json";
                  inherit path;
                })
                (lib.foldl' (acc: c: acc // c.monitoring.dashboards) {} inputs.self.lib.hostConfigs)
              );
            }
          ];
        };
      };
    };

    tunnel.ingress."grafana.${server.domain}" = "http://127.0.0.1:${toString ports.grafana}";
    tailnet.services.grafana."https:443" = "http://127.0.0.1:${toString ports.grafana}";

    monitoring.scrapeConfigs = [
      {
        job_name = "grafana";
        static_configs = [
          {
            targets = ["${config.networking.hostName}:${toString ports.grafana}"];
          }
        ];
      }
    ];

    environment.persistence."/persist".directories = [
      {
        # Owned here, not left to the module: a root-owned bind mount cannot
        # be written by grafana, and tmpfiles may run before the mount exists.
        directory = "/var/lib/grafana";
        user = "grafana";
        group = "grafana";
        mode = "0700";
      }
    ];
  };
}

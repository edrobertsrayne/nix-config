{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.cadvisor = {config, ...}: {
    imports = [inputs.self.modules.nixos.docker-health];

    services = {
      cadvisor = {
        enable = true;
        port = ports.exporters.cadvisor;
        # Scraped from another host over the tailnet; the LAN is untrusted
        # (modules/networking.nix), so only tailscale0 can reach it.
        listenAddress = "0.0.0.0";
      };
    };

    monitoring.scrapeConfigs = [
      {
        job_name = "cadvisor";
        static_configs = [
          {
            targets = ["${config.networking.hostName}:${toString ports.exporters.cadvisor}"];
          }
        ];
      }
    ];

    monitoring.dashboards.cadvisor = ./dashboards/cadvisor.json;
  };
}

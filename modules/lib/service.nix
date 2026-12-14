{
  inputs,
  lib,
  ...
}: let
  inherit (inputs.self.settings.server) domain tailnet;
in {
  flake.lib = {
    svcUrl = name: "https://${name}.${tailnet}";

    # Imported by the service's own aspect, on the host that runs it: the host's
    # tunnel publishes it, and homepage and blackbox collect the tile and probe
    # from every host.
    mkService = {
      name,
      subdomain,
      port,
      group,
      description,
      icon,
      aliases ? [],
      probe ? true,
      probePath ? "",
      # Tailscale Service name, for services something else talks to or that
      # need to skip Cloudflare (upload size, timeouts).
      tailnet ? null,
    }: {config, ...}: let
      origin = "http://127.0.0.1:${toString port}";
      viaTailnet = tailnet != null;
      svc = inputs.self.lib.svcUrl tailnet;
    in {
      tunnel.ingress = lib.genAttrs (map (s: "${s}.${domain}") ([subdomain] ++ aliases)) (_: origin);

      tailnet.services = lib.optionalAttrs viaTailnet {
        ${tailnet}."https:443" = origin;
      };

      homepage.services.${group} = [
        {
          ${name} = {
            href = "https://${subdomain}.${domain}";
            inherit description icon;
            siteMonitor =
              if viaTailnet
              then svc
              else if config.services.homepage-dashboard.enable
              then origin
              else "http://${config.networking.hostName}:${toString port}";
          };
        }
      ];

      # Keyed by name, not URL: the key becomes the probe's instance label, so
      # Grafana legends and ntfy alerts say "Prowlarr" rather than the URL.
      # probePath aims the probe at a health endpoint where the service has
      # one; see modules/blackbox-exporter.nix.
      monitoring.probeTargets = lib.optionalAttrs probe {
        ${name} = "${
          if viaTailnet
          then svc
          else origin
        }${probePath}";
      };
    };
  };
}

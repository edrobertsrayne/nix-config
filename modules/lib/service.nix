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
    # from every host. A host without a tunnel keeps its services on the
    # tailnet.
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
      # Skip Cloudflare Access: the service has its own login or must be
      # reachable by anyone with the link.
      bypass ? false,
      # Tailscale Service name, for services something else talks to or that
      # need to skip Cloudflare (upload size, timeouts).
      tailnet ? null,
    }: {config, ...}: let
      origin = "http://127.0.0.1:${toString port}";
      viaTailnet = tailnet != null;
      svc = inputs.self.lib.svcUrl tailnet;
      public = config.tunnel.id != null;
      byHost = "http://${config.networking.hostName}:${toString port}";
      names = map (s: "${s}.${domain}") ([subdomain] ++ aliases);
    in {
      tunnel.ingress = lib.mkIf public (lib.genAttrs names (_: origin));
      tunnel.bypass = lib.optionals (public && bypass) names;

      tailnet.services = lib.optionalAttrs viaTailnet {
        ${tailnet}."https:443" = origin;
      };

      homepage.services.${group} = [
        {
          ${name} = {
            href =
              if public
              then "https://${subdomain}.${domain}"
              else if viaTailnet
              then svc
              else byHost;
            inherit description icon;
            siteMonitor =
              if viaTailnet
              then svc
              else if config.services.homepage-dashboard.enable
              then origin
              else byHost;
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

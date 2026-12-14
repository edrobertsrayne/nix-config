{inputs, ...}: let
  inherit (inputs.self.settings) ports;
  inherit (inputs.self.settings.server) domain njordDomain;
  tunnel = "23c4423f-ec30-423b-ba18-ba18904ddb85";
in {
  flake.modules.nixos = {
    # thor's only public way in: an outbound tunnel to Cloudflare that forwards
    # every name under the domain to nginx on loopback, behind Cloudflare Access.
    cloudflared = {config, ...}: {
      age.secrets.cloudflared.file = ../secrets/cloudflare-thor.age;

      services.cloudflared = {
        enable = true;
        tunnels."${tunnel}" = {
          credentialsFile = config.age.secrets.cloudflared.path;
          default = "http_status:404";
          ingress = {
            "*.${domain}" = "http://127.0.0.1:80";
          };
        };
      };
    };

    # Grafana, ntfy and n8n straight from heimdallr, so alerting stays reachable
    # when thor is down. Explicit CNAMEs for these names override the wildcard
    # that points at thor's tunnel; same locally-managed rule as below.
    cloudflared-heimdallr = {config, ...}: {
      age.secrets.cloudflared.file = ../secrets/cloudflare-heimdallr.age;

      services.cloudflared = {
        enable = true;
        tunnels."6785e781-84e1-45e9-8050-af94e80b6a99" = {
          credentialsFile = config.age.secrets.cloudflared.path;
          default = "http_status:404";
          ingress = {
            "grafana.${domain}" = "http://127.0.0.1:${toString ports.grafana}";
            "ntfy.${domain}" = "http://127.0.0.1:${toString ports.ntfy}";
            "n8n.${domain}" = "http://127.0.0.1:${toString ports.n8n}";
          };
        };
      };
    };

    # Dokploy's apps on njord, under their own zone. The tunnel must stay
    # locally-managed (`cloudflared tunnel create`, not the dashboard): a
    # remotely-managed tunnel pushes its dashboard ingress over this config.
    cloudflared-njord = {config, ...}: {
      age.secrets.cloudflared.file = ../secrets/cloudflare-njord.age;

      services.cloudflared = {
        enable = true;
        tunnels."6150ace9-a2a6-4444-b1ad-8b20d96e0f5b" = {
          credentialsFile = config.age.secrets.cloudflared.path;
          default = "http_status:404";
          ingress = {
            "*.${njordDomain}" = "http://127.0.0.1:80";
          };
        };
      };
    };
  };
}

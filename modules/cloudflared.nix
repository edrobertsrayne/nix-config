{inputs, ...}: let
  inherit (inputs.self.settings.server) domain njordDomain;
  tunnel = "23c4423f-ec30-423b-ba18-ba18904ddb85";
in {
  # thor's only public way in: an outbound tunnel to Cloudflare that forwards
  # every name under the domain to nginx on loopback, behind Cloudflare Access.
  flake.modules.nixos.cloudflared = {config, ...}: {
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

  # Dokploy's apps on njord, under their own zone. The tunnel must stay
  # locally-managed (`cloudflared tunnel create`, not the dashboard): a
  # remotely-managed tunnel pushes its dashboard ingress over this config.
  flake.modules.nixos.cloudflared-njord = {config, ...}: {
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
}

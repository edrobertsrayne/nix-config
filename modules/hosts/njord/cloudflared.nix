{inputs, ...}: let
  inherit (inputs.self.settings.server) njordDomain;
in {
  # Dokploy's apps, under their own zone. Locally-managed, like thor's tunnel.
  flake.modules.nixos.njord = {config, ...}: {
    age.secrets.cloudflared.file = ../../../secrets/cloudflare-njord.age;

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

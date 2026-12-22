{inputs, ...}: let
  inherit (inputs.self.settings) server ports;
  url = "n8n.${server.domain}";
  port = ports.n8n;
in {
  flake.modules.nixos.n8n.imports = [
    (inputs.self.lib.mkService {
      name = "n8n";
      subdomain = "n8n";
      inherit port;
      group = "Productivity";
      description = "Workflow automation";
      icon = "n8n.png";
      probePath = "/healthz";
      bypass = true;
      tailnet = "n8n";
    })
    ({config, ...}: {
      imports = [inputs.self.modules.nixos.docker];

      # `N8N_ENCRYPTION_KEY=<key>`: it protects the credentials stored in the
      # database, so it must stay the key the data was created with.
      age.secrets.n8n.file = ../secrets/n8n.age;

      # Not the nixpkgs package: n8n is unfree, so Hydra does not build it and
      # an aarch64 host would compile it from source. The official image is
      # multi-arch. Floating tag + --pull=always follows the repo convention for
      # rolling images (kutt.nix).
      # NixOS defaults to podman, whose storage is not persisted here.
      virtualisation.oci-containers.backend = "docker";

      virtualisation.oci-containers.containers.n8n = {
        image = "docker.n8n.io/n8nio/n8n:latest";
        autoStart = true;
        # Loopback only: Docker's own iptables rules bypass networking.firewall,
        # so 0.0.0.0 would expose it on the LAN. The tunnel (Access-gated) and
        # svc:n8n both connect from loopback. Auth is n8n's own user management.
        ports = ["127.0.0.1:${toString port}:5678"];
        volumes = ["/var/lib/n8n:/home/node/.n8n"];
        environment = {
          N8N_HOST = url;
          WEBHOOK_URL = "https://${url}/";
          N8N_EDITOR_BASE_URL = "https://${url}/";
          GENERIC_TIMEZONE = "Europe/London";
          TZ = "Europe/London";
        };
        environmentFiles = [config.age.secrets.n8n.path];
        extraOptions = ["--pull=always"];
      };

      # The module already orders this after network-online.target, but DNS can
      # still fail at boot; --pull=always then exits at once and the default
      # start limit gives up within seconds, leaving n8n down until reset.
      systemd.services.docker-n8n = {
        startLimitIntervalSec = 0;
        serviceConfig.RestartSec = 10;
      };

      environment.persistence."/persist".directories = [
        {
          # The container's node user is uid 1000.
          directory = "/var/lib/n8n";
          user = "1000";
          group = "1000";
          mode = "0700";
        }
        "/var/lib/docker"
      ];
    })
  ];
}

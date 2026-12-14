{inputs, ...}: let
  inherit (inputs.self.settings) server ports hosts;
  url = "n8n.${server.domain}";
  port = ports.n8n;
in {
  # thor-side vhost; n8n runs on heimdallr.
  flake.modules.nixos.n8n-proxy = inputs.self.lib.mkProxiedService {
    name = "n8n";
    subdomain = "n8n";
    inherit port;
    group = "Productivity";
    description = "Workflow automation";
    icon = "n8n.png";
    probePath = "/healthz";
    host = hosts.heimdallr.tailnetName;
  };

  flake.modules.nixos.n8n = {config, ...}: {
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
      # Published on the tailnet address only. Docker's own iptables rules
      # bypass networking.firewall, so 0.0.0.0 would expose it on the LAN.
      # Reached by thor's nginx (Access-gated, or the tailnet). Auth is n8n's
      # own user management plus Access on the vhost; no extra nginx
      # basic-auth layer, per repo policy.
      # Loopback too, for the host's own tunnel (tunnel.ingress below).
      ports = [
        "${hosts.heimdallr.tailnetAddress}:${toString port}:5678"
        "127.0.0.1:${toString port}:5678"
      ];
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

    tunnel.ingress.${url} = "http://127.0.0.1:${toString port}";
    tailnet.services.n8n."https:443" = "http://127.0.0.1:${toString port}";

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
  };
}

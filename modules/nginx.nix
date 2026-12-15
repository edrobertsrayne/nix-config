_: {
  # Not a reverse proxy for the services: each is published by its own host's
  # tunnel and Tailscale Service. Left only for what those can't do, on
  # loopback: Bar Assistant's subpath routing and BentoPDF's static files.
  flake.modules.nixos.nginx = {
    services.nginx = {
      enable = true;
      recommendedProxySettings = true;
      recommendedOptimisation = true;
      recommendedGzipSettings = true;

      appendHttpConfig = ''
        map $http_upgrade $connection_upgrade {
          default upgrade;
          "" close;
        }
      '';
    };
  };
}

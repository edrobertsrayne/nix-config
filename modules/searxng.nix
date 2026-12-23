{inputs, ...}: let
  inherit (inputs.self.settings) server ports;
  url = "search.${server.domain}";
  port = ports.searxng;
in {
  flake.modules.nixos.searxng = {config, ...}: {
    imports = [
      (inputs.self.lib.mkService {
        name = "SearXNG";
        subdomain = "search";
        inherit port;
        group = "Tools";
        description = "Private search engine";
        icon = "searxng.png";
        probePath = "/healthz";
        tailnet = "search";
      })
    ];

    age.secrets.searxng.file = ../secrets/searxng.age;
    services.searx = {
      enable = true;
      environmentFile = config.age.secrets.searxng.path;
      settings.server = {
        inherit port;
        base_url = "https://${url}";
        # Loopback only: the tunnel (Access-gated) and svc:search both connect
        # from there. Defence-in-depth against a firewall regression.
        bind_address = "127.0.0.1";
      };
      settings.search.formats = [
        "html"
        # json stays: n8n's SearXNG tool (searXngApi credential) consumes
        # this API for web search. Safe now that it's loopback-only behind
        # Access. csv/rss dropped - unused.
        "json"
      ];
    };

    # Startup checks the network and exits 1 if it isn't up yet at boot.
    systemd.services.searx = {
      startLimitIntervalSec = 0;
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = "30s";
      };
    };
  };
}

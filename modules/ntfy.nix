{inputs, ...}: let
  inherit (inputs.self.settings) server ports hosts;
  url = "ntfy.${server.domain}";
  port = ports.ntfy;
in {
  # thor-side vhost; ntfy runs on heimdallr.
  flake.modules.nixos.ntfy-proxy = inputs.self.lib.mkProxiedService {
    name = "Ntfy";
    subdomain = "ntfy";
    inherit port;
    group = "Tools";
    description = "Push notifications";
    icon = "ntfy.png";
    probePath = "/v1/health";
    host = hosts.heimdallr.tailnetName;
  };

  flake.modules.nixos.ntfy = {
    services.ntfy-sh = {
      enable = true;
      settings = {
        base-url = "https://${url}";
        listen-http = ":${toString port}";
        behind-proxy = true;
      };
    };

    tunnel.ingress.${url} = "http://127.0.0.1:${toString port}";

    environment.persistence."/persist".directories = ["/var/lib/private/ntfy-sh"];
  };
}

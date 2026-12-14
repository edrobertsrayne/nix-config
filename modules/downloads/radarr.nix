{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.radarr.imports = [
    (inputs.self.lib.mkService {
      name = "Radarr";
      subdomain = "radarr";
      port = ports.media.radarr;
      description = "Movie manager";
      icon = "radarr.png";
      group = "Media";
      probePath = "/ping";
      tailnet = "radarr";
    })
    (inputs.self.lib.mkArr {
      service = "radarr";
      port = ports.media.radarr;
      secret = ../../secrets/radarr-apikey.age;
    })
  ];
}

{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.sonarr.imports = [
    (inputs.self.lib.mkService {
      name = "Sonarr";
      subdomain = "sonarr";
      port = ports.media.sonarr;
      description = "TV series manager";
      icon = "sonarr.png";
      group = "Media";
      probePath = "/ping";
      tailnet = "sonarr";
    })
    (inputs.self.lib.mkArr {
      service = "sonarr";
      port = ports.media.sonarr;
      secret = ../../secrets/sonarr-apikey.age;
    })
  ];
}

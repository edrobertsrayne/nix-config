{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.lidarr.imports = [
    (inputs.self.lib.mkService {
      name = "Lidarr";
      subdomain = "lidarr";
      port = ports.media.lidarr;
      description = "Music manager";
      icon = "lidarr.png";
      group = "Media";
      probePath = "/ping";
      tailnet = "lidarr";
    })
    (inputs.self.lib.mkArr {
      service = "lidarr";
      port = ports.media.lidarr;
      secret = ../../secrets/lidarr-apikey.age;
    })
  ];
}

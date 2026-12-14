{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.prowlarr.imports = [
    (inputs.self.lib.mkService {
      name = "Prowlarr";
      subdomain = "prowlarr";
      port = ports.media.prowlarr;
      description = "Indexer manager";
      icon = "prowlarr.png";
      group = "Media";
      probePath = "/ping";
      tailnet = "prowlarr";
    })
    ({pkgs, ...}: {
      imports = [
        (inputs.self.lib.mkArr {
          service = "prowlarr";
          port = ports.media.prowlarr;
          secret = ../../secrets/prowlarr-apikey.age;
          dynamicUser = true;
          umask = false;

          dataDir = null;
        })
      ];

      services.flaresolverr.enable = true;

      # server.nix disables fontconfig; flaresolverr's headless Chromium SIGABRTs
      # in Skia when no fonts exist. Same fix as karakeep's browser.
      fonts = {
        fontconfig.enable = true;
        packages = [pkgs.noto-fonts];
      };

      systemd.services.flaresolverr.serviceConfig = {
        MemoryHigh = "768M";
        MemoryMax = "1G"; # prevent OOM causing crash loops on VM
      };
    })
  ];
}

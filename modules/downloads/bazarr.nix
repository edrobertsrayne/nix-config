{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.bazarr.imports = [
    (inputs.self.lib.mkService {
      name = "Bazarr";
      subdomain = "bazarr";
      port = ports.media.bazarr;
      group = "Media";
      description = "Subtitle manager";
      icon = "bazarr.png";
      tailnet = "bazarr";
    })
    ({
      config,
      lib,
      ...
    }: let
      cfg = config.services.bazarr;
    in {
      users.users.${cfg.user}.extraGroups = ["tank"];
      systemd.services.bazarr.serviceConfig.UMask = lib.mkForce "0002";
      services.bazarr = {
        enable = true;
        settings.general.port = ports.media.bazarr;
        dataDir = "/srv/bazarr";
      };
    })
  ];
}

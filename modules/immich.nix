{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.immich = {config, ...}: let
    cfg = config.services.immich;
    mediaDir = "/mnt/ssd/immich";
  in {
    imports = [
      inputs.self.modules.nixos.intel-vaapi
      inputs.self.modules.nixos.postgresql
      (inputs.self.lib.mkService {
        name = "Immich";
        subdomain = "photos";
        port = ports.immich;
        group = "Library";
        description = "Photo library";
        icon = "immich.png";
        probePath = "/api/server/ping";
        tailnet = "photos";
      })
    ];

    services.immich = {
      enable = true;
      port = ports.immich;
      # 0.0.0.0, not 127.0.0.1: mobile apps still set to <tailscale-ip>:2283
      # keep working; svc:photos is the preferred server URL (no Access login,
      # no Cloudflare upload cap). The public name returns the Access login as
      # a 302, which the app mishandles. No openFirewall, so only loopback and
      # tailscale0 (trusted) reach this port.
      host = "0.0.0.0";
      mediaLocation = mediaDir;
    };

    users.users.${cfg.user}.extraGroups = ["video" "render"];

    systemd.tmpfiles.rules = [
      "d ${mediaDir} 0755 ${cfg.user} ${cfg.group} -"
    ];

    systemd.services.systemd-tmpfiles-setup.after = ["mnt-ssd.mount"];

    environment.persistence."/persist".directories = ["/var/lib/redis-immich"];
  };
}

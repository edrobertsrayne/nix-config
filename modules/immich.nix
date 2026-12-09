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
      (inputs.self.lib.mkProxiedService {
        name = "Immich";
        subdomain = "photos";
        port = ports.immich;
        group = "Library";
        description = "Photo library";
        icon = "immich.png";
        host = "127.0.0.1";
        probePath = "/api/server/ping";
        # nginx defaults to 1 MB, which rejects photo/video uploads with 413.
        # Settings match Immich's reverse-proxy guide.
        extraConfig = ''
          client_max_body_size 50000m;
          proxy_request_buffering off;
          client_body_buffer_size 1024k;
          proxy_read_timeout 600s;
          proxy_send_timeout 600s;
          send_timeout 600s;
        '';
      })
    ];

    services.immich = {
      enable = true;
      port = ports.immich;
      # 0.0.0.0, not 127.0.0.1: the mobile app uses <tailscale-ip>:2283, not
      # the hostname. With Tailscale down the hostname resolves publicly and
      # returns the Access login as a 302, which the app mishandles; IP:port
      # just times out. The firewall is the boundary, not the bind address: no
      # openFirewall, so only loopback (nginx) and tailscale0 (trusted) reach
      # this port. Unlike the loopback-only admin UIs
      # (transmission/searxng/n8n), this has a non-Access client.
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

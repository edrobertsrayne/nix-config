_: {
  flake.modules.nixos.samba = {
    services.samba = {
      enable = true;
      # Deliberate: SMB stays reachable from the untrusted LAN bridge (br0, not
      # just tailscale0) so home devices like Sonos can browse `media`/`music`
      # without tailnet setup.
      openFirewall = true;
      settings = {
        global = {
          "workgroup" = "WORKGROUP";
          "security" = "user";
          "guest account" = "nobody";
          # Deliberate, not an oversight: unknown/blank usernames (Sonos and
          # similar appliances that don't send credentials) fall through to
          # guest rather than being rejected, so anonymous read of
          # `media`/`music` keeps working. Guests only read; `ipad` is the one
          # writable share and needs a password, for a device without
          # Tailscale. Other writable access is NFS, gated by the tailnet.
          "map to guest" = "bad user";
        };
        "media" = {
          "path" = "/mnt/storage/media";
          "browseable" = "yes";
          "read only" = "yes";
          "guest ok" = "yes";
        };
        "music" = {
          "path" = "/mnt/ssd/music";
          "browseable" = "yes";
          "read only" = "yes";
          "guest ok" = "yes";
        };
        "ipad" = {
          "path" = "/mnt/ssd/ipad";
          "browseable" = "yes";
          "read only" = "no";
          "guest ok" = "no";
          "valid users" = "ipad";
          "force user" = "ipad";
          "force group" = "ipad";
          "create mask" = "0660";
          "directory mask" = "0770";
        };
      };
    };

    users.users.ipad = {
      isSystemUser = true;
      group = "ipad";
    };
    users.groups.ipad = {};

    systemd.tmpfiles.rules = [
      "d /mnt/ssd/ipad 0770 ipad ipad -"
    ];

    systemd.services.systemd-tmpfiles-setup.after = ["mnt-ssd.mount"];

    services.samba-wsdd.enable = true;

    environment.persistence."/persist".directories = ["/var/lib/samba"];
  };
}

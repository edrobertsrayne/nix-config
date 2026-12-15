{inputs, ...}: let
  inherit (inputs.self.settings) ports;
  service = "slskd";
  downloadDir = "/mnt/ssd/downloads/slskd";
in {
  flake.modules.nixos.slskd.imports = [
    (inputs.self.lib.mkService {
      name = "Slskd";
      subdomain = "slskd";
      port = ports.media.slskd;
      group = "Media";
      description = "Soulseek client";
      icon = "slskd.png";
      probePath = "/health";
      tailnet = "slskd";
    })
    ({
      config,
      lib,
      ...
    }: let
      cfg = config.services.${service};
    in {
      age.secrets.slskd.file = ../../secrets/slskd.age;

      users.users.${cfg.user}.extraGroups = ["tank"];

      systemd.tmpfiles.rules = [
        # 2775: setgid so slskd's own per-album subdirs inherit group tank
        # (not slskd's primary group) - required for lidarr/soularr (tank
        # members) to delete imported files after copying them out.
        "d ${downloadDir}/complete 2775 ${cfg.user} tank -"
        "d ${downloadDir}/incomplete 2775 ${cfg.user} tank -"
      ];

      services.slskd = {
        enable = true;
        # Opens ONLY the soulseek P2P listen port (50300), not the web UI -
        # see the nixpkgs option description. Required for inbound peer
        # connections; without it slskd reports as firewalled. Web port 5030
        # is reachable only from loopback and the tailnet.
        openFirewall = true;
        environmentFile = config.age.secrets.slskd.path;
        settings = {
          web = {
            port = ports.media.slskd;
            # Access gates the public name and tailnet grants gate
            # svc:slskd; the web port is not LAN-exposed. soularr also relies
            # on this being off (soularr.nix: api_key = disabled).
            authentication.disabled = true;
          };
          soulseek.listen_port = ports.media.slskdListen;
          directories = {
            downloads = "${downloadDir}/complete";
            incomplete = "${downloadDir}/incomplete";
          };
          shares.directories = ["${downloadDir}/complete"];
        };
      };

      systemd.services.${service} = {
        # .NET 10.0.14 puts named mutexes in $XDG_RUNTIME_DIR/.dotnet, or
        # $HOME/.dotnet when that is unset. A system unit has no XDG_RUNTIME_DIR
        # and the slskd home is /var/empty, so slskd cannot take its singleton
        # mutex and exits at startup.
        environment.XDG_RUNTIME_DIR = "/run/${service}";

        serviceConfig = {
          RuntimeDirectory = service;
          RuntimeDirectoryMode = "0700";
          # slskd exits 0 when it cannot start, which on-failure does not retry.
          # always retries and trips SystemdUnitRestartLooping and ProbeFailed;
          # the delay keeps it clear of the start rate limit, which would stop the
          # retries.
          Restart = lib.mkForce "always";
          RestartSec = "30s";
          UMask = lib.mkForce "0002";
          # shares.directories == directories.downloads here (downloads-only sharing),
          # so drop the auto-derived ReadOnlyPaths that would otherwise conflict
          # with ReadWritePaths for the same directory.
          ReadOnlyPaths = lib.mkForce [];
        };
      };

      environment.persistence."/persist".directories = ["/var/lib/slskd"];
    })
  ];
}

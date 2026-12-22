let
  thor = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfbR2f2V1ytWjQUKe1qOddc4JXqQj611nBnPGSmZHFR";
  mimir = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINjoqEaJlW/vlhvAgxLt55X2y/aRIk2GFpgo2QjdUaQy";
  njord = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBYunsI7HgINF4hXx77spX9+UrG/BqmqkNFAP5O4++oY";
  heimdallr = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGzMecIeNuWCzNg7CxVOlkTydc5Q1nIr7gc6hyh+KCdr";
  systems = [thor];
  heimdallrSystems = [thor heimdallr];
  mimirSystems = [thor mimir];
  njordSystems = [thor njord];
  users = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINW5tgMzPytrfk373U9EfL5ol6No9lIelF6dL8ZYSe0B ed@thor"
  ];
in {
  "tailscale.age".publicKeys = mimirSystems ++ [heimdallr] ++ users;
  "homepage.age".publicKeys = systems ++ users;
  "hermes-agent.age".publicKeys = systems ++ users;
  "cloudflare-thor.age".publicKeys = systems ++ users;
  "cloudflare-njord.age".publicKeys = njordSystems ++ users;
  "cloudflare-heimdallr.age".publicKeys = heimdallrSystems ++ users;
  "cloudflare-tunnel-sync.age".publicKeys = heimdallrSystems ++ users;
  "karakeep.age".publicKeys = systems ++ users;
  "kutt.age".publicKeys = systems ++ users;
  "n8n.age".publicKeys = heimdallrSystems ++ users;
  "searxng.age".publicKeys = systems ++ users;
  "blocky-postgres.age".publicKeys = heimdallrSystems ++ users;
  "grafana-postgres.age".publicKeys = heimdallrSystems ++ users;
  "grafana.age".publicKeys = heimdallrSystems ++ users;
  "bar-assistant.age".publicKeys = systems ++ users;
  "hindsight.age".publicKeys = systems ++ users;
  "hindsight-db.age".publicKeys = systems ++ users;
  "slskd.age".publicKeys = mimirSystems ++ users;
  "radarr-apikey.age".publicKeys = mimirSystems ++ users;
  "sonarr-apikey.age".publicKeys = mimirSystems ++ users;
  "lidarr-apikey.age".publicKeys = mimirSystems ++ users;
  "prowlarr-apikey.age".publicKeys = mimirSystems ++ users;
  "sabnzbd.age".publicKeys = mimirSystems ++ users;
  "restic-heimdallr.age".publicKeys = heimdallrSystems ++ users;
  "user-password.age".publicKeys = systems ++ users;
  "root-password.age".publicKeys = systems ++ users;
  "restic-password.age".publicKeys = heimdallrSystems ++ users;
  "restic-rest-users.age".publicKeys = systems ++ users;
}

let
  thor = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfbR2f2V1ytWjQUKe1qOddc4JXqQj611nBnPGSmZHFR";
  mimir = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINjoqEaJlW/vlhvAgxLt55X2y/aRIk2GFpgo2QjdUaQy";
  njord = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBYunsI7HgINF4hXx77spX9+UrG/BqmqkNFAP5O4++oY";
  heimdallr = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGzMecIeNuWCzNg7CxVOlkTydc5Q1nIr7gc6hyh+KCdr";
  systems = [thor];
  mimirSystems = [thor mimir];
  njordSystems = [thor njord];
  users = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINW5tgMzPytrfk373U9EfL5ol6No9lIelF6dL8ZYSe0B ed@thor"
  ];
in {
  "tailscale.age".publicKeys = mimirSystems ++ [heimdallr] ++ users;
  "wifi.age".publicKeys = [heimdallr] ++ users;
  "homepage.age".publicKeys = systems ++ users;
  "cloudflare-thor.age".publicKeys = systems ++ users;
  "cloudflare-njord.age".publicKeys = njordSystems ++ users;
  "cloudflare-dns.age".publicKeys = systems ++ users;
  "karakeep.age".publicKeys = systems ++ users;
  "kutt.age".publicKeys = systems ++ users;
  "n8n.age".publicKeys = systems ++ users;
  "searxng.age".publicKeys = systems ++ users;
  "grafana.age".publicKeys = systems ++ users;
  "bar-assistant.age".publicKeys = systems ++ users;
  "slskd.age".publicKeys = mimirSystems ++ users;
  "radarr-apikey.age".publicKeys = mimirSystems ++ users;
  "sonarr-apikey.age".publicKeys = mimirSystems ++ users;
  "lidarr-apikey.age".publicKeys = mimirSystems ++ users;
  "prowlarr-apikey.age".publicKeys = mimirSystems ++ users;
  "sabnzbd.age".publicKeys = mimirSystems ++ users;
  "user-password.age".publicKeys = systems ++ users;
  "root-password.age".publicKeys = systems ++ users;
  "restic-password.age".publicKeys = systems ++ users;
  "restic-rest-users.age".publicKeys = systems ++ users;
}

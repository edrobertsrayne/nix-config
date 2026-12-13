_: {
  # Pushes to the REST server on thor (modules/restic-server.nix), which keeps
  # the repo append-only and prunes it. Metrics and logs are not backed up.
  flake.modules.nixos.heimdallr-backup = {config, ...}: {
    age.secrets = {
      restic-password.file = ../../../secrets/restic-password.age;
      restic-heimdallr.file = ../../../secrets/restic-heimdallr.age;
    };

    services.restic.backups.heimdallr = {
      repositoryFile = config.age.secrets.restic-heimdallr.path;
      passwordFile = config.age.secrets.restic-password.path;
      initialize = true;
      paths = [
        "/var/lib/n8n"
        "/var/lib/grafana"
        "/var/lib/private/ntfy-sh"
      ];
      timerConfig = {
        OnCalendar = "03:00";
        RandomizedDelaySec = "30m";
        Persistent = true;
      };
    };
  };
}

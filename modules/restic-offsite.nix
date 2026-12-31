{inputs, ...}: {
  # Copies the local repos to a Hetzner Storage Box. See
  # modules/hosts/thor/README.md for restores.
  flake.modules.nixos.restic-offsite = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.backup.restic;
    restic = lib.getExe pkgs.restic;
    passwordFile = config.age.secrets.restic-password.path;

    host = "u768828.your-storagebox.de";
    user = "u768828";
    port = 23;
    remoteRepo = name: "sftp:${user}@${host}:restic/${name}";

    # Smallest first, so a long Immich upload doesn't hold up the others.
    names = ["thor-state" "odin" "freyja" "thor-ipad" "thor-immich"];
    offsite = f: lib.listToAttrs (map (name: lib.nameValuePair "offsite-${name}" (f name)) names);
    unit = name: "restic-backups-offsite-${name}";
    units = map (name: "${unit name}.service") names;
    localUnits =
      map (name: "restic-backups-${name}.service")
      ["thor-state" "thor-immich" "thor-ipad" "clients-odin" "clients-freyja"];

    job = name:
      cfg.jobDefaults
      // {
        repository = remoteRepo name;
        timerConfig = null;
        # A percentage would download gigabytes of Immich every night.
        checkOpts = ["--with-cache" "--read-data-subset=100M"];
        backupPrepareCommand = ''
          #!${pkgs.runtimeShell}
          set -euo pipefail
          export RESTIC_FROM_PASSWORD_FILE=${passwordFile}
          status=0
          ${restic} cat config --no-lock >/dev/null || status=$?
          if [ "$status" -eq 10 ]; then
            ${restic} init --from-repo ${cfg.repos.${name}} --copy-chunker-params
          elif [ "$status" -ne 0 ]; then
            exit "$status"
          fi
          # An upload cut off by a reboot leaves a stale lock, which would
          # block the copy before the job's own unlock is reached.
          ${restic} unlock
          ${restic} copy --no-lock --from-repo ${cfg.repos.${name}}
        '';
      };

    # Chained so only one repo uses the uplink at a time.
    ordering = i: name:
      lib.nameValuePair (unit name) {
        after = localUnits ++ lib.take i units;
        unitConfig = {
          RequiresMountsFor = [cfg.repos.${name}];
          ConditionPathExists = "${cfg.repos.${name}}/config";
        };
      };
  in {
    imports = [inputs.self.modules.nixos.restic];

    age.secrets.hetzner-storagebox-key.file = ../secrets/hetzner-storagebox-key.age;

    programs.ssh = {
      knownHosts.storagebox = {
        hostNames = ["[${host}]:${toString port}"];
        publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIICf9svRenC/PLKIL9nk6K/pxQgoiFC41wTNvoIncOxs";
      };
      # Here rather than in restic's sftp options, so that the units, the
      # metrics and the restic-offsite-* wrappers all connect the same way.
      extraConfig = ''
        Host ${host}
          User ${user}
          Port ${toString port}
          IdentityFile ${config.age.secrets.hetzner-storagebox-key.path}
          IdentitiesOnly yes
          BatchMode yes
          StrictHostKeyChecking yes
          ServerAliveInterval 60
          ServerAliveCountMax 5
      '';
    };

    # The sources are only ever read with --no-lock: a root-owned lock left in
    # a client repo stops that client's backups, and a lock on thor's own repos
    # would fail their nightly prune if an upload ran that long.
    services.restic.backups = offsite job;

    systemd = {
      services =
        lib.listToAttrs (lib.imap0 ordering names)
        // {
          restic-offsite = {
            description = "Copy the restic repos offsite";
            wants = units ++ ["restic-offsite-metrics.service"];
            serviceConfig = {
              Type = "oneshot";
              ExecStart = "${pkgs.coreutils}/bin/true";
            };
          };

          # Run after the copies and once per boot rather than hourly, to keep
          # SFTP traffic down.
          restic-offsite-metrics = {
            description = "Publish offsite restic snapshot freshness as node-exporter textfile metrics";
            after = units ++ ["network-online.target"];
            wants = ["network-online.target"];
            path = [config.programs.ssh.package];
            unitConfig.RequiresMountsFor = ["/mnt/storage"];
            environment.RESTIC_CACHE_DIR = "/var/cache/restic-offsite-metrics";
            serviceConfig = {
              Type = "oneshot";
              ExecStart = cfg.mkMetricsScript {
                file = "restic-offsite";
                repos = offsite (name: {
                  repository = remoteRepo name;
                  presentIf = "${cfg.repos.${name}}/config";
                });
              };
              CacheDirectory = "restic-offsite-metrics";
              CacheDirectoryMode = "0700";
            };
          };
        };

      timers = {
        restic-offsite = {
          description = "Copy the restic repos offsite nightly";
          wantedBy = ["timers.target"];
          # After the local backups (01:00), the auto-upgrade reboot window
          # (04:00) and the client prunes (05:00).
          timerConfig = {
            OnCalendar = "06:00";
            RandomizedDelaySec = "30m";
            Persistent = true;
          };
        };
        restic-offsite-metrics = {
          description = "Restore the offsite restic metrics after boot";
          wantedBy = ["timers.target"];
          timerConfig.OnBootSec = "10m";
        };
      };
    };
  };
}

{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.loki = {
    config,
    pkgs,
    ...
  }: let
    logAlertRules = pkgs.writeText "log-alerts.yml" ''
      groups:
        - name: log-alerts
          interval: 1m
          rules:
            # Counts per unit, not per host: a shutdown stops every unit once,
            # so one guest restart logs one failure each for units that exit
            # non-zero on SIGTERM. Only "Failed with result" is counted: it
            # covers every failure type and is logged once per failure. The 1h
            # window catches slow loops: acme-order-renew retried every 15m for
            # 8 days without tripping a 5m window. The 20m window and for: 30m
            # drop a burst of failures at boot that settles within minutes.
            - alert: SystemdUnitCrashLooping
              expr: |
                sum by (host, name) (
                  count_over_time(
                    {job="systemd-journal", unit="init.scope"} |= "Failed with result" | regexp `^(?P<name>\S+): Failed with result` [1h]
                  )
                ) > 2
                and
                sum by (host, name) (
                  count_over_time(
                    {job="systemd-journal", unit="init.scope"} |= "Failed with result" | regexp `^(?P<name>\S+): Failed with result` [20m]
                  )
                ) > 0
              for: 30m
              labels:
                severity: critical
              annotations:
                summary: Systemd unit crash-looping on {{ $labels.host }}
                description: "{{ $labels.name }} has failed {{ $value }} times in the last 1h, restarted by Restart= or a timer so it may never settle into a failed state — check journalctl -u {{ $labels.name }}"

            - alert: OomKill
              expr: |
                sum by (host) (
                  count_over_time(
                    {job="systemd-journal", unit=""} |~ "(?i)out of memory|oom-killer" [5m]
                  )
                ) > 0
              labels:
                severity: critical
              annotations:
                summary: OOM kill detected on {{ $labels.host }}
                description: "A process was killed by the OOM killer"

            - alert: ZfsKernelError
              expr: |
                sum by (host) (
                  count_over_time(
                    {job="systemd-journal", unit=""} |~ "ZFS:" |~ "(?i)error|degraded|fault|corrupt" [10m]
                  )
                ) > 0
              labels:
                severity: critical
              annotations:
                summary: ZFS kernel error on {{ $labels.host }}
                description: "ZFS reported an error in the kernel log"

            - alert: KernelHardFault
              expr: |
                sum by (host) (
                  count_over_time(
                    {job="systemd-journal", unit=""} |~ "(?i)kernel panic|hard lockup|machine check exception|general protection fault" [5m]
                  )
                ) > 0
              labels:
                severity: critical
              annotations:
                summary: Kernel hard fault on {{ $labels.host }}
                description: "Kernel panic, hard lockup, or machine check exception detected"

            - alert: SystemdCoredump
              expr: |
                sum by (host) (
                  count_over_time({unit=~"systemd-coredump.*"} [10m])
                ) > 0
              labels:
                severity: warning
              annotations:
                summary: Process coredump on {{ $labels.host }}
                description: "systemd-coredump recorded a crash"
    '';
  in {
    services = {
      loki = {
        enable = true;
        configuration = {
          server.http_listen_port = ports.loki;
          auth_enabled = false;

          # Loki's default interface list has no match on heimdallr, so memberlist
          # init fails unless an address is given.
          common = {
            instance_addr = "127.0.0.1";
            replication_factor = 1;
            ring.kvstore.store = "inmemory";
          };

          ingester = {
            lifecycler.final_sleep = "0s";
            chunk_idle_period = "1h";
            max_chunk_age = "1h";
            chunk_target_size = 999999;
            chunk_retain_period = "30s";
          };

          schema_config.configs = [
            {
              from = "2024-01-01";
              store = "tsdb";
              object_store = "filesystem";
              schema = "v13";
              index = {
                prefix = "index_";
                period = "24h";
              };
            }
          ];

          storage_config = {
            tsdb_shipper = {
              active_index_directory = "/var/lib/loki/tsdb-index";
              cache_location = "/var/lib/loki/tsdb-cache";
            };
            filesystem.directory = "/var/lib/loki/chunks";
          };

          limits_config = {
            reject_old_samples = true;
            reject_old_samples_max_age = "720h"; # 30 days
            retention_period = "720h"; # 30 days
          };

          table_manager = {
            retention_deletes_enabled = true;
            retention_period = "720h"; # 30 days
          };

          compactor = {
            working_directory = "/var/lib/loki/compactor";
            compaction_interval = "10m";
            retention_enabled = true;
            retention_delete_delay = "2h";
            retention_delete_worker_count = 150;
            delete_request_store = "filesystem";
          };

          ruler = {
            storage = {
              type = "local";
              local.directory = "/var/lib/loki/rules";
            };
            rule_path = "/var/lib/loki/rules-temp";
            alertmanager_url = "http://127.0.0.1:${toString ports.alertmanager}";
            enable_api = true;
          };
        };
      };

      grafana.provision.datasources.settings = {
        deleteDatasources = [
          {
            name = "Loki";
            orgId = 1;
          }
        ];

        datasources = [
          {
            name = "Loki";
            uid = "loki";
            type = "loki";
            access = "proxy";
            url = "http://127.0.0.1:${toString ports.loki}";
          }
        ];
      };
    };

    # The default start limit gives up within seconds of a boot-time failure,
    # leaving loki down until someone resets it.
    systemd.services.loki = {
      startLimitIntervalSec = 0;
      serviceConfig.RestartSec = 10;
    };

    tailnet.services.loki."https:443" = "http://127.0.0.1:${toString ports.loki}";

    monitoring.scrapeConfigs = [
      {
        job_name = "loki";
        static_configs = [
          {
            targets = ["${config.networking.hostName}:${toString ports.loki}"];
          }
        ];
      }
    ];

    environment.persistence."/persist".directories = [
      {
        # Owned here, not left to the module: a root-owned bind mount cannot
        # be written by loki, and tmpfiles may run before the mount exists.
        directory = "/var/lib/loki";
        user = "loki";
        group = "loki";
        mode = "0700";
      }
    ];

    monitoring.dashboards.system-errors-warnings = ./dashboards/system-errors-warnings.json;

    # Loki's local ruler expects rules at
    # <storage.local.directory>/<tenant>/<file>.yml; with auth_enabled=false the
    # tenant is "fake".
    #
    # L+, not L: plain L only creates the symlink if the path doesn't exist, so
    # it silently stops tracking rule changes after the first deploy.
    systemd.tmpfiles.rules = [
      "d /var/lib/loki/rules 0750 loki loki -"
      "d /var/lib/loki/rules/fake 0750 loki loki -"
      "d /var/lib/loki/rules-temp 0750 loki loki -"
      "L+ /var/lib/loki/rules/fake/log-alerts.yml - - - - ${logAlertRules}"
    ];
  };
}

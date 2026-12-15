{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.blocky = {
    config,
    pkgs,
    lib,
    ...
  }: let
    # The query log lives on the host that runs Grafana, which publishes its
    # Postgres as svc:postgres. Both resolvers reach it by that name (the host
    # in the blocky-postgres URL); Grafana, on the same host, uses loopback.
    holdsQueryLog = config.services.grafana.enable;
    queryLogUrl = "/run/credentials/blocky.service/query-log-url";
  in {
    # Tailscale proxies these from 127.0.0.1, which the default pg_hba
    # already accepts with a password; the tailnet grant decides who gets here.
    tailnet.services = lib.mkIf holdsQueryLog {
      postgres."tcp:5432" = "tcp://127.0.0.1:${toString config.services.postgresql.settings.port}";
    };

    age.secrets = {
      blocky-postgres = {
        file = ../secrets/blocky-postgres.age;
        # Read by the password oneshot below; blocky gets it through
        # LoadCredential as root.
        owner = lib.mkIf holdsQueryLog "postgres";
      };
      # Raw password for Grafana's blocky datasource; read by Grafana's
      # $__file and, through LoadCredential, by the password oneshot.
      grafana-postgres = lib.mkIf holdsQueryLog {
        file = ../secrets/grafana-postgres.age;
        owner = "grafana";
      };
    };

    services = {
      resolved.enable = lib.mkForce false;

      blocky = {
        enable = true;
        # The check runs in the build sandbox, where the query log URL
        # credential does not exist.
        enableConfigCheck = false;
        settings = {
          ports = {
            inherit (ports) dns;
            http = ports.blocky;
          };
          # strict: fallbacks are queried only after every earlier entry fails
          # (the default parallel_best races all of them on every query). Quad9
          # is first because Mullvad shut down its public DoH servers in its
          # favour. Entries are unfiltered since blocky does its own blocklist
          # filtering.
          upstreams = {
            groups.default = [
              "https://dns10.quad9.net/dns-query"
              "https://cloudflare-dns.com/dns-query"
              "https://dns.google/dns-query"
            ];
            strategy = "strict";
          };
          # Thor has no real IPv6 internet transit (only ULA addresses from
          # router advertisements), so any IPv6 upstream attempt fails
          # immediately with "no route to host". v4-only avoids that dead path.
          connectIPVersion = "v4";
          prometheus = {
            enable = true;
            path = "/metrics";
          };
          caching = {
            minTime = "5m";
            maxTime = "30m";
            prefetching = true;
          };
          bootstrapDns = {
            upstream = "https://dns10.quad9.net/dns-query";
            ips = ["9.9.9.10"];
          };
          queryLog = {
            type = "postgresql";
            target = "file:${queryLogUrl}";
            logRetentionDays = 30;
            # Once these run out blocky logs to the console until restarted;
            # 30 x 10s rides out tailscaled starting and a heimdallr reboot.
            creationAttempts = 30;
            creationCooldown = "10s";
          };
          blocking = {
            loading.strategy = "fast";
            # The hagezi lists come from raw.githubusercontent, not jsDelivr,
            # which 403s the oversized package. `wildcard/` is the format blocky
            # parses; the `adblock/` variants are ABP syntax.
            denylists = {
              ads = [
                "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/pro.txt"
                "https://v.firebog.net/hosts/AdguardDNS.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/popupads.txt"
                (pkgs.writeText "adblock.txt" ''
                  mediavisor.doubleclick.net
                  affiliationjs.s3.amazonaws.com
                  afs.googlesyndication.com
                '')
              ];
              trackers = [
                "https://v.firebog.net/hosts/Easyprivacy.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.amazon.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.apple.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.huawei.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.winoffice.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.tiktok.extended.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.lgwebos.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.vivo.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.oppo-realme.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/native.xiaomi.txt"
                # Malware, phishing, cryptojacking and scam domains. The full
                # `tif` list is 2.2M entries; `medium` is the tier that fits a
                # resolver also holding everything above it.
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/tif.medium.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/dyndns.txt"
                "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/hoster.txt"
                (pkgs.writeText "trackers.txt" ''
                  api.luckyorange.com
                  cdn.luckyorange.com
                  w1.luckyorange.com
                  ads.facebook.com
                  advertising.twitter.com
                  widgets.pinterest.com
                  samsung-com.112.2o7.net
                  api.bugsnag.com
                  app.bugsnag.com
                  browser.sentry-cdn.com
                  app.getsentry.com
                  adm.hotjar.com
                  identify.hotjar.com
                  insights.hotjar.com
                  surveys.hotjar.com
                  tools.mouseflow.com
                  cdn-test.mouseflow.com
                  realtime.luckyorange.com
                  claritybt.freshmarketer.com
                  fwtracks.freshmarketer.com
                  udcm.yahoo.com
                  log.fc.yahoo.com
                  adtech.yahooinc.com
                  appmetrica.yandex.ru
                  metrika.yandex.ru
                '')
              ];
            };
            allowlists = {
              ads = [
                (pkgs.writeText "whitelist.txt" ''
                  clients4.google.com
                  clients2.google.com
                  s.youtube.com
                  video-stats.youtube.com
                  www.googleapis.com
                  youtubei.googleapis.com
                  oauthaccountmanager.googleapis.com
                  android.clients.google.com
                  reminders-pa.googleapis.com
                  firestore.googleapis.com
                  gstaticadssl.l.google.com
                  googleapis.l.google.com
                  dl.google.com
                  redirector.gvt1.com
                  mtalk.google.com
                '')
              ];
            };
            clientGroupsBlock = {
              default = [
                "ads"
                "trackers"
              ];
            };
          };
        };
      };

      postgresql = lib.mkIf holdsQueryLog {
        ensureDatabases = ["blocky"];
        ensureUsers = [
          {
            name = "blocky";
            ensureDBOwnership = true;
          }
          # Grafana reads the query log for the blocky-query dashboard.
          {name = "grafana";}
        ];
      };

      grafana.provision.datasources.settings = {
        deleteDatasources = [
          {
            name = "Blocky";
            orgId = 1;
          }
        ];

        datasources = [
          {
            name = "Blocky";
            uid = "blocky-postgres";
            type = "postgres";
            access = "proxy";
            url = "127.0.0.1:${toString config.services.postgresql.settings.port}";
            user = "grafana";
            secureJsonData.password = "$__file{${config.age.secrets.grafana-postgres.path}}";
            jsonData = {
              database = "blocky";
              sslmode = "disable";
              postgresVersion = 1600;
            };
          }
        ];
      };
    };

    systemd.services =
      {
        blocky = {
          wants = ["tailscaled.service"];
          after =
            ["tailscaled.service" "tailscaled-autoconnect.service"]
            ++ lib.optionals holdsQueryLog ["tailscale-services.service" "postgresql.service"];
          serviceConfig.LoadCredential = "query-log-url:${config.age.secrets.blocky-postgres.path}";
        };
      }
      // lib.optionalAttrs holdsQueryLog {
        # Postgres has no hook for a password from a file, and the secret holds
        # the whole connection URL for the other resolver, so pull the password
        # back out of it.
        blocky-postgres-password = {
          description = "Set the blocky role's password from the agenix secret";
          # The role is created by postgresql-setup, not by postgresql itself.
          after = ["postgresql-setup.service"];
          requires = ["postgresql-setup.service"];
          before = ["blocky.service"];
          wantedBy = ["multi-user.target"];
          serviceConfig = {
            Type = "oneshot";
            User = "postgres";
          };
          script = ''
            pw=$(${pkgs.gnused}/bin/sed -E 's|^postgres://blocky:([^@]+)@.*|\1|' ${config.age.secrets.blocky-postgres.path})
            echo "ALTER ROLE blocky PASSWORD :'pw';" \
              | ${config.services.postgresql.package}/bin/psql -d blocky -v pw="$pw"
          '';
        };

        # ensureUsers creates the role but cannot grant on a table, and
        # log_entries is created by blocky at runtime rather than by a schema
        # we control. ALTER DEFAULT PRIVILEGES covers tables blocky creates
        # later; the plain GRANT covers whatever already exists.
        grafana-postgres-password = {
          description = "Set the grafana role's password from the agenix secret";
          after = ["postgresql-setup.service"];
          requires = ["postgresql-setup.service"];
          before = ["grafana.service"];
          wantedBy = ["multi-user.target"];
          serviceConfig = {
            Type = "oneshot";
            User = "postgres";
            LoadCredential = "pw:${config.age.secrets.grafana-postgres.path}";
          };
          script = ''
            echo "ALTER ROLE grafana PASSWORD :'pw';" \
              | ${config.services.postgresql.package}/bin/psql -d blocky -v pw="$(< "$CREDENTIALS_DIRECTORY/pw")"
          '';
        };

        blocky-grafana-grants = {
          description = "Grant Grafana read access to the blocky query log";
          after = [
            "postgresql.service"
            "blocky.service"
          ];
          requires = ["postgresql.service"];
          wantedBy = ["multi-user.target"];
          serviceConfig = {
            Type = "oneshot";
            User = "postgres";
          };
          script = ''
            ${config.services.postgresql.package}/bin/psql -d blocky <<'SQL'
              GRANT USAGE ON SCHEMA public TO grafana;
              GRANT SELECT ON ALL TABLES IN SCHEMA public TO grafana;
              ALTER DEFAULT PRIVILEGES FOR ROLE blocky IN SCHEMA public
                GRANT SELECT ON TABLES TO grafana;
            SQL
          '';
        };
      };

    networking.firewall = {
      allowedTCPPorts = [ports.dns];
      allowedUDPPorts = [ports.dns];
    };

    monitoring.scrapeConfigs = [
      {
        job_name = "blocky";
        static_configs = [
          {
            targets = ["${config.networking.hostName}:${toString ports.blocky}"];
          }
        ];
      }
    ];

    monitoring.dashboards = {
      blocky = ./dashboards/blocky.json;
      blocky-query = ./dashboards/blocky-query.json;
    };
  };
}

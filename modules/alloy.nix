{inputs, ...}: let
  inherit (inputs.self.settings) ports hosts;
in {
  # Ships the systemd journal to Loki on heimdallr. One aspect for every host:
  # the only thing that differs is the `host` label, which follows the
  # hostname.
  flake.modules.nixos.alloy = {
    config,
    pkgs,
    ...
  }: let
    alloyConfig = pkgs.writeText "config.alloy" ''
      loki.relabel "journal" {
        rule {
          source_labels = ["__journal__systemd_unit"]
          target_label  = "unit"
        }
        rule {
          source_labels = ["__journal__hostname"]
          target_label  = "hostname"
        }
        rule {
          source_labels = ["__journal_priority_keyword"]
          target_label  = "level"
        }
        forward_to = []
      }

      loki.source.journal "read" {
        max_age       = "12h"
        labels        = { job = "systemd-journal", host = "${config.networking.hostName}" }
        relabel_rules = loki.relabel.journal.rules
        forward_to    = [loki.process.reclassify.receiver]
      }

      // Docker's journald driver tags all container stderr as priority 3, so
      // INFO lines from tools that log there (meilisearch, soularr) show up
      // as errors (meilisearch also wraps them in ANSI colour). Anchored to each tool's level position so an ERROR line
      // that merely mentions INFO in its body keeps its level.
      loki.process "reclassify" {
        stage.match {
          selector = `{level="error"} |~ "^((?:\\x1b\\[[0-9;]*m)*\\S+Z(?:\\x1b\\[[0-9;]*m)*\\s+(?:\\x1b\\[[0-9;]*m)*\\s*INFO\\b|\\[INFO\\|)"`
          stage.static_labels {
            values = { level = "info" }
          }
        }
        // SvelteKit logs every scanner 404/405 (/.env, credentials.json, ...) to stderr.
        stage.match {
          selector = `{level="error"} |~ "^(?:\\x1b\\[[0-9;]*m)*\\[40[45]\\] "`
          stage.static_labels {
            values = { level = "info" }
          }
        }
        forward_to = [loki.write.default.receiver]
      }

      loki.write "default" {
        endpoint {
          url = "http://${hosts.heimdallr.tailnetName}:${toString ports.loki}/loki/api/v1/push"
        }
      }
    '';
  in {
    services = {
      alloy = {
        enable = true;
        configPath = alloyConfig;
        # alloy binds 127.0.0.1 by default; Prometheus on heimdallr scrapes it
        # over the tailnet (the LAN is untrusted, modules/networking.nix).
        extraFlags = [
          "--disable-reporting"
          "--server.http.listen-addr=0.0.0.0:${toString ports.alloy}"
        ];
      };
    };

    monitoring.scrapeConfigs = [
      {
        job_name = "alloy";
        static_configs = [
          {
            targets = ["${config.networking.hostName}:${toString ports.alloy}"];
          }
        ];
      }
    ];

    environment.persistence."/persist".directories = ["/var/lib/private/alloy"];
  };
}

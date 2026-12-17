_: {
  # Cross-aspect option declarations. Always present in every nixosConfiguration
  # (wired into the base module list in modules/lib/hosts.nix) so that service
  # aspects can write to these options without depending on the consuming
  # aspect being imported.
  flake.modules.nixos.interfaces = {lib, ...}: {
    options = {
      homepage.services = lib.mkOption {
        type = lib.types.attrsOf (lib.types.listOf lib.types.attrs);
        default = {};
        description = "Service tiles keyed by group name; each service module appends its entry here.";
      };

      tunnel = {
        id = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "UUID of this host's locally-managed Cloudflare tunnel, if it has one.";
        };

        ingress = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = {};
          description = "Public hostnames this host serves straight through its own Cloudflare tunnel, mapped to the local origin URL. The host's tunnel aspect serves them and owns their DNS records.";
        };

        bypass = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Names from tunnel.ingress that skip Cloudflare Access. The host's sync unit owns one bypass Access app for each; every other name falls under the wildcard allow app managed in the dashboard.";
        };
      };

      tailnet.services = lib.mkOption {
        type = lib.types.attrsOf (lib.types.attrsOf lib.types.str);
        default = {};
        example = {
          grafana."https:443" = "http://127.0.0.1:3000";
          postgres."tcp:5432" = "tcp://127.0.0.1:5432";
        };
        description = "Tailscale Services this host serves, keyed by service name (reachable as <name>.<tailnet>.ts.net). Each maps a `tailscale serve` listener (`https:<port>`, `http:<port>`, `tcp:<port>`, `tls-terminated-tcp:<port>`) to its local origin. The name follows whichever host declares it.";
      };

      monitoring = {
        probeTargets = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = {};
          description = "HTTP URLs probed by blackbox-exporter, keyed by the display name that becomes each probe's instance label.";
        };

        scrapeConfigs = lib.mkOption {
          type = lib.types.listOf lib.types.attrs;
          default = [];
          description = "Prometheus scrape jobs for the metrics this host exposes, targeting it by hostname. The host running Prometheus collects them from every host.";
        };

        dashboards = lib.mkOption {
          type = lib.types.attrsOf lib.types.path;
          default = {};
          description = "Grafana dashboard JSON keyed by filename stem; each module appends the dashboard for the metrics it owns.";
        };
      };
    };
  };
}

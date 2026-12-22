{inputs, ...}: let
  lib = inputs.nixpkgs.lib;
  heimdallr = inputs.self.nixosConfigurations.heimdallr.config;
  alertmanager = heimdallr.services.prometheus.alertmanager;
  ntfy = heimdallr.services.prometheus.alertmanager-ntfy;
  ports = inputs.self.settings.ports;
in {
  perSystem = {
    pkgs,
    system,
    ...
  }:
    lib.optionalAttrs (system == "x86_64-linux") (let
      # Heimdallr's config is aarch64; evaluate its settings here, but run the
      # behavioural check against the x86_64 build of the same nixpkgs package
      # rather than building aarch64 packages on x86.
      yaml = pkgs.formats.yaml {};

      stub = {lib, ...}: {
        options.systemd.services = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = {};
        };
        options.meta = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = {};
        };
      };

      upstreamModule = "${inputs.nixpkgs}/nixos/modules/services/monitoring/prometheus/alertmanager-ntfy.nix";
      evalModule = modules:
        lib.evalModules {
          modules = [upstreamModule stub] ++ modules;
          specialArgs = {inherit pkgs;};
        };

      disabled =
        (evalModule [
          {
            services.prometheus.alertmanager-ntfy.enable = false;
          }
        ]).config;

      incomplete = builtins.tryEval (
        let
          config =
            (evalModule [
              {
                services.prometheus.alertmanager-ntfy = {
                  enable = true;
                  settings.ntfy.notification.topic = "x";
                };
              }
            ]).config;
        in
          config.services.prometheus.alertmanager-ntfy.settings.ntfy.baseurl
      );

      secrets = {
        ntfyBasicUser = "ntfy-basic-user";
        ntfyBasicPassword = "ntfy-basic-password-s3cret";
        ntfyToken = "ntfy-token-s3cret";
        httpUser = "alertmanager-user";
        httpPassword = "alertmanager-password-s3cret";
        incompleteUser = "incomplete-user";
      };

      baseSettings =
        ntfy.settings
        // {
          http = ntfy.settings.http // {addr = "127.0.0.1:__BRIDGE_PORT__";};
          ntfy = ntfy.settings.ntfy // {baseurl = "http://127.0.0.1:__MOCK_PORT__";};
        };

      withNtfy = extra: baseSettings // {ntfy = baseSettings.ntfy // extra;};
      withHttp = extra: baseSettings // {http = baseSettings.http // extra;};

      scenarioSettings = {
        base = baseSettings;
        ntfy-basic-auth = withNtfy {
          auth.basic = {
            username = secrets.ntfyBasicUser;
            password = secrets.ntfyBasicPassword;
          };
        };
        ntfy-token-auth = withNtfy {auth.token = secrets.ntfyToken;};
        ntfy-incomplete-auth = withNtfy {
          auth.basic = {username = secrets.incompleteUser;};
        };
        http-auth = withHttp {
          auth = {
            username = secrets.httpUser;
            password = secrets.httpPassword;
          };
        };
        http-incomplete-auth = withHttp {
          auth = {username = secrets.incompleteUser;};
        };
        timeout = withNtfy {timeout = "1s";};
        async = withNtfy {async = true;};
      };

      configFiles =
        lib.mapAttrs' (
          name: settings:
            lib.nameValuePair "${name}.yml" (yaml.generate "heimdallr-ntfy-${name}.yml" settings)
        )
        scenarioSettings;

      configDir = pkgs.linkFarm "heimdallr-ntfy-test-configs" (
        lib.mapAttrsToList (name: path: {inherit name path;}) configFiles
      );

      fixture = {
        enable = ntfy.enable;
        settings = ntfy.settings;
        service = {
          exists = heimdallr.systemd.services ? alertmanager-ntfy;
          wantedBy = heimdallr.systemd.services.alertmanager-ntfy.wantedBy;
          execStart = builtins.unsafeDiscardStringContext heimdallr.systemd.services.alertmanager-ntfy.serviceConfig.ExecStart;
          restart = heimdallr.systemd.services.alertmanager-ntfy.serviceConfig.Restart;
          dynamicUser = heimdallr.systemd.services.alertmanager-ntfy.serviceConfig.DynamicUser;
        };
        alertmanager = {
          enable = alertmanager.enable;
          port = alertmanager.port;
          configuration = alertmanager.configuration;
        };
        prometheus = {
          enable = heimdallr.services.prometheus.enable;
          alertmanagers = heimdallr.services.prometheus.alertmanagers;
        };
        ntfySh = {
          enable = heimdallr.services.ntfy-sh.enable;
          listenHttp = heimdallr.services.ntfy-sh.settings.listen-http;
          baseUrl = heimdallr.services.ntfy-sh.settings.base-url;
        };
        disabled = {
          enable = disabled.services.prometheus.alertmanager-ntfy.enable;
          hasService = disabled.systemd.services ? alertmanager-ntfy;
        };
        incompleteRejected = !incomplete.success;
        ports = {
          inherit (ports) alertmanager alertmanagerNtfy ntfy;
        };
      };

      fixtureJson = pkgs.writeText "heimdallr-ntfy-fixture.json" (builtins.toJSON fixture);
      secretsJson = pkgs.writeText "heimdallr-ntfy-secrets.json" (builtins.toJSON secrets);
      testScript = ../tests/heimdallr-ntfy/test_alertmanager_ntfy.py;
    in {
      checks = {
        heimdallr-ntfy-config =
          pkgs.runCommand "heimdallr-ntfy-config-check" {
            nativeBuildInputs = [pkgs.python3];
            FIXTURE_JSON = "${fixtureJson}";
          } ''
            mkdir -p "$out"
            python3 ${testScript} config 2>&1
          '';

        heimdallr-ntfy-behaviour =
          pkgs.runCommand "heimdallr-ntfy-behaviour-check" {
            nativeBuildInputs = [pkgs.python3];
            ALERTMANAGER_NTFY = "${pkgs.alertmanager-ntfy}/bin/alertmanager-ntfy";
            CONFIG_DIR = "${configDir}";
            SECRETS_JSON = "${secretsJson}";
          } ''
            mkdir -p "$out"
            python3 ${testScript} behaviour 2>&1
          '';
      };
    });
}

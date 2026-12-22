{inputs, ...}: let
  inherit (inputs.self.settings) ports;
  net = "hindsight";
in {
  flake.modules.nixos.hindsight = {
    config,
    lib,
    pkgs,
    ...
  }: let
    # Digest pins match upstream's docker-compose/external-pg at v1.4.0.
    hindsightImage = "images.hindsight.ai/hindsight:1.4.0@sha256:608bcc867c373e7f2728d192b1c24def4f45ccbf2b31b3275fe16296ed2d59a2";
    dbImage = "pgvector/pgvector:pg18@sha256:63e9cea029fb69c2afb405eadc3e39e40d0619028d7745d203c04fd3352d3f2d";
    backups = "/var/lib/hindsight/backups";
  in {
    age.secrets = {
      hindsight = {
        file = ../secrets/hindsight.age;
        mode = "0400";
      };
      hindsight-db = {
        file = ../secrets/hindsight-db.age;
        mode = "0400";
      };
    };

    # Tailnet-only: mkService would add Cloudflare ingress because thor has a
    # tunnel; Hindsight must not be public.
    tailnet.services.hindsight."https:443" = "http://127.0.0.1:${toString ports.hindsight}";

    virtualisation.oci-containers.backend = "docker";

    systemd = {
      services = {
        init-hindsight-network = {
          after = ["docker.service"];
          requires = ["docker.service"];
          wantedBy = ["multi-user.target"];
          serviceConfig.Type = "oneshot";
          script = ''
            ${pkgs.docker}/bin/docker network inspect ${net} >/dev/null 2>&1 \
              || ${pkgs.docker}/bin/docker network create ${net}
          '';
        };

        "docker-hindsight-db" = {
          after = ["init-hindsight-network.service"];
          requires = ["init-hindsight-network.service"];
        };

        "docker-hindsight" = {
          after = ["init-hindsight-network.service"];
          requires = ["init-hindsight-network.service"];
          unitConfig.RequiresMountsFor = [backups];

          serviceConfig.ExecStartPre = pkgs.writeShellScript "hindsight-db-ready" ''
            for _ in $(seq 1 60); do
              ${pkgs.docker}/bin/docker exec hindsight-db pg_isready -U hindsight_user -d hindsight_db >/dev/null 2>&1 && exit 0
              sleep 2
            done
            echo "hindsight-db never accepted connections" >&2
            exit 1
          '';

          # /health/ready also checks the database; give first boot the image's
          # 300-second startup window.
          serviceConfig.ExecStartPost = pkgs.writeShellScript "hindsight-ready" ''
            for _ in $(seq 1 60); do
              ${lib.getExe pkgs.curl} -fsS -o /dev/null http://127.0.0.1:${toString ports.hindsight}/health/ready && exit 0
              sleep 5
            done
            echo "hindsight API never became ready on 127.0.0.1:${toString ports.hindsight}" >&2
            exit 1
          '';
        };

        # Restic excludes /srv/docker, so the named PostgreSQL volume is not
        # backed up. Write a logical archive under /persist before the nightly
        # thor-state backup snapshots it.
        hindsight-backup = {
          after = ["docker-hindsight.service"];
          wants = ["docker-hindsight.service"];
          unitConfig.RequiresMountsFor = [backups];
          serviceConfig.Type = "oneshot";
          script = ''
            set -euo pipefail
            next=${backups}/hindsight-next.zip
            rm -f "$next"
            ${pkgs.docker}/bin/docker exec hindsight hindsight-admin backup "$next"
            test -s "$next"
            mv -f "$next" ${backups}/hindsight.zip
          '';
        };

        restic-backups-thor-state = {
          wants = ["hindsight-backup.service"];
          after = ["hindsight-backup.service"];
        };
      };

      tmpfiles.rules = [
        "d /var/lib/hindsight 0755 root root -"
      ];
    };

    virtualisation.oci-containers.containers = {
      hindsight-db = {
        image = dbImage;
        autoStart = true;
        environment = {
          POSTGRES_USER = "hindsight_user";
          POSTGRES_DB = "hindsight_db";
        };
        environmentFiles = [config.age.secrets.hindsight-db.path];
        volumes = ["hindsight_pg_data:/var/lib/postgresql/18/docker"];
        extraOptions = ["--network=${net}"];
      };

      hindsight = {
        image = hindsightImage;
        autoStart = true;
        dependsOn = ["hindsight-db"];
        ports = ["127.0.0.1:${toString ports.hindsight}:8888"];
        volumes = ["${backups}:/backups"];
        environment = {
          HINDSIGHT_ENABLE_CP = "false";
          HINDSIGHT_API_HOST = "0.0.0.0";
          HINDSIGHT_API_PORT = "8888";
          HINDSIGHT_API_LLM_PROVIDER = "opencode-go";
          HINDSIGHT_API_LLM_MODEL = "deepseek-v4.1-flash";
          HINDSIGHT_API_LLM_BASE_URL = "https://opencode.ai/inference/go/openai/v1";
          HINDSIGHT_API_WORKER_ID = "hindsight-thor";
          HINDSIGHT_API_TENANT_EXTENSION = "hindsight_api.extensions.builtin.tenant:ApiKeyTenantExtension";
        };
        environmentFiles = [config.age.secrets.hindsight.path];
        extraOptions = ["--network=${net}" "--shm-size=1g" "--stop-timeout=75"];
      };
    };

    environment.persistence."/persist".directories = [
      {
        directory = backups;
        user = "1000";
        group = "1000";
        mode = "0700";
      }
    ];
  };
}

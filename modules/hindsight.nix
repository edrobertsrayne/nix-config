{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.hindsight = {config, ...}: {
    imports = [
      # Only the UI goes through mkService: it is the Access-gated public
      # name. The API is declared below, because mkService would also publish
      # it on the tunnel.
      (inputs.self.lib.mkService {
        name = "Hindsight";
        subdomain = "hindsight";
        port = ports.hindsight;
        group = "Productivity";
        description = "Agent memory";
        icon = "mdi-brain";
      })
    ];

    age.secrets.hindsight.file = ../secrets/hindsight.age;

    tailnet.services.hindsight."https:443" = "http://127.0.0.1:${toString ports.hindsightApi}";

    monitoring.probeTargets."Hindsight API" = "${inputs.self.lib.svcUrl "hindsight"}/health";

    # The image runs as UID 1000 and keeps its embedded Postgres here. Under
    # /srv, so the thor-state restic snapshot covers it.
    systemd.tmpfiles.rules = ["d /srv/hindsight 0750 1000 1000 -"];

    # Not in nixpkgs, so it runs as a container.
    virtualisation.oci-containers.containers.hindsight = {
      image = "images.hindsight.ai/hindsight:latest";
      autoStart = true;
      ports = [
        "127.0.0.1:${toString ports.hindsightApi}:8888"
        "127.0.0.1:${toString ports.hindsight}:9999"
      ];
      volumes = ["/srv/hindsight:/home/hindsight/.pg0"];
      environment = {
        HINDSIGHT_API_LLM_PROVIDER = "openai";
        HINDSIGHT_API_LLM_BASE_URL = "https://opencode.ai/zen/go/v1";
        HINDSIGHT_API_LLM_MODEL = "deepseek-v4.1-flash";
        HINDSIGHT_API_WORKER_ID = "thor";
        # OpenCode Go rejects chat requests without a session id.
        HINDSIGHT_API_LLM_DEFAULT_HEADERS = builtins.toJSON {"x-opencode-session" = "hindsight";};
      };
      environmentFiles = [config.age.secrets.hindsight.path];
      # Embedded Postgres needs the time to shut down cleanly and a larger
      # /dev/shm than the default.
      extraOptions = ["--pull=always" "--shm-size=1g" "--stop-timeout=75"];
    };
  };
}

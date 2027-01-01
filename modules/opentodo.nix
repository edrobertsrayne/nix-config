{inputs, ...}: let
  inherit (inputs.self.settings) server ports;
  port = ports.opentodo;
in {
  flake.modules.nixos.opentodo = {
    imports = [
      (inputs.self.lib.mkService {
        name = "OpenTodo";
        subdomain = "todo";
        inherit port;
        group = "Tools";
        description = "To-do list";
        icon = "mdi-checkbox-marked-outline";
        tailnet = "todo";
        bypass = true;
      })
    ];

    # The distroless image runs as uid 65532, so the bind mount must be owned
    # by it. Under /srv, so already covered by the thor-state restic snapshot.
    systemd.tmpfiles.rules = ["d /srv/opentodo 0750 65532 65532 -"];

    # Not in nixpkgs. `:stable` is the latest release; `:latest` tracks
    # unreleased main.
    virtualisation.oci-containers.containers.opentodo = {
      image = "ghcr.io/opentodoapp/opentodo:stable";
      autoStart = true;
      ports = ["127.0.0.1:${toString port}:8080"];
      volumes = ["/srv/opentodo:/data"];
      environment = {
        OPENTODO_BASE_URL = "https://todo.${server.domain}";
        OPENTODO_ALLOW_SIGNUP = "false";
        # First account becomes owner; the one-time code is in the container
        # log, so nobody else can claim it before the owner does.
        OPENTODO_SETUP_CODE = "required";
      };
      extraOptions = ["--pull=always"];
    };
  };
}

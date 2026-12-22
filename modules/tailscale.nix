_: {
  flake.modules.nixos.tailscale = {
    pkgs,
    lib,
    config,
    ...
  }: let
    # Not services.tailscale.serve: its set-config file picks the listener from
    # the target's scheme, so an http:// origin gets a plain-HTTP listener
    # rather than TLS on the tailnet name. The CLI's --https terminates TLS and
    # proxies to http://. Services this host no longer declares are cleared,
    # which also stops advertising them.
    syncServices = pkgs.writeShellApplication {
      name = "tailscale-services";
      runtimeInputs = [config.services.tailscale.package pkgs.gnugrep pkgs.jq];
      text = ''
        wanted=(${lib.escapeShellArgs (map (n: "svc:${n}") (lib.attrNames config.tailnet.services))})

        tailscale serve status --json | jq -r '.Services // {} | keys[]' |
          while read -r svc; do
            if ! printf '%s\n' "''${wanted[@]}" | grep -qxF "$svc"; then
              tailscale serve clear "$svc"
            fi
          done

        ${lib.concatLines (lib.concatLists (lib.mapAttrsToList (name:
            lib.mapAttrsToList (listener: origin: let
              parts = lib.splitString ":" listener;
            in "tailscale serve --service=${lib.escapeShellArg "svc:${name}"} --${lib.head parts}=${lib.last parts} ${lib.escapeShellArg origin}"))
          config.tailnet.services))}
      '';
    };
  in {
    age.secrets = {
      tailscale.file = ../secrets/tailscale.age;
    };
    environment.systemPackages = with pkgs; [tailscale];
    services.tailscale = {
      enable = true;
      authKeyFile = config.age.secrets.tailscale.path;
      extraUpFlags = ["--ssh"];
    };
    networking.firewall = {
      trustedInterfaces = [config.services.tailscale.interfaceName];
      allowedUDPPorts = [config.services.tailscale.port];
      checkReversePath = "loose";
    };

    systemd.services.tailscale-services = {
      wantedBy = ["multi-user.target"];
      wants = ["tailscaled.service"];
      after = ["tailscaled.service" "tailscaled-autoconnect.service"];
      startLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = lib.getExe syncServices;
        Restart = "on-failure";
        RestartSec = "30s";
      };
    };

    # Waits for BackendState=Running; with no network at boot it hits its 90s
    # start timeout and is never retried.
    systemd.services.tailscaled-autoconnect = {
      startLimitIntervalSec = 0;
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = "30s";
      };
    };

    environment.persistence."/persist".directories = ["/var/lib/tailscale"];
  };
}

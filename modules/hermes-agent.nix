{inputs, ...}: {
  flake.modules.nixos.hermes-agent = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.services.hermes-agent;
  in {
    imports = [inputs.hermes-agent.nixosModules.default];

    # `OPENCODE_GO_API_KEY=<key>`; the module merges it into $HERMES_HOME/.env,
    # so it stays out of the store.
    age.secrets.hermes-agent.file = ../secrets/hermes-agent.age;

    services.hermes-agent = {
      enable = true;
      settings = {
        model = {
          provider = "opencode-go";
          default = "deepseek-v4.1-flash";
        };
        agent.reasoning_effort = "max";
      };
      environmentFiles = [config.age.secrets.hermes-agent.path];
      # Not an impermanence bind mount: the module writes config.yaml and .env
      # during activation, before that mount exists, so the mount would hide
      # them. /persist is already mounted in stage 1.
      stateDir = "/persist/var/lib/hermes";
    };

    # Not addToSystemPackages: that shares the state dir with the hermes group,
    # but Hermes chmods it back to 0700 whenever it saves a credential. The CLI
    # runs as the service user instead, so `ssh -t thor hermes` shares the
    # gateway's sessions, memory and cron.
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "hermes" ''
        exec /run/wrappers/bin/sudo -u ${cfg.user} \
          ${pkgs.coreutils}/bin/env -C ${cfg.workingDirectory} \
          HERMES_HOME=${cfg.stateDir}/.hermes ${cfg.package}/bin/hermes "$@"
      '')
      # Hermes Desktop's SSH connection runs `python3` on this host, and NixOS
      # has none on PATH by default.
      pkgs.python3
    ];
  };
}

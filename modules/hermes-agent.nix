{inputs, ...}: {
  flake.modules.nixos.hermes-agent = {
    config,
    pkgs,
    ...
  }: let
    cfg = config.services.hermes-agent;
  in {
    imports = [inputs.hermes-agent.nixosModules.default];

    age.secrets.hermes-agent.file = ../secrets/hermes-agent.age;

    services.hermes-agent = {
      enable = true;
      settings = {
        model = {
          provider = "opencode-go";
          default = "deepseek-v4.1-flash";
        };
        agent.reasoning_effort = "high";
        auxiliary = let
          kimi = {
            provider = "opencode-go";
            model = "kimi-k3.1-pro";
            reasoning_effort = "high";
          };
        in {
          review = kimi;
          kanban_decomposer = kimi;
        };
      };
      environmentFiles = [config.age.secrets.hermes-agent.path];
      stateDir = "/persist/var/lib/hermes";
    };

    # Not addToSystemPackages: that shares the state dir with the hermes group,
    # but Hermes chmods it back to 0700 whenever it saves a credential. The CLI
    # runs as the service user instead, so `ssh -t thor hermes` shares the
    # gateway's sessions, memory and cron.
    environment.systemPackages = with pkgs; [
      (writeShellScriptBin "hermes" ''
        exec /run/wrappers/bin/sudo -u ${cfg.user} \
          ${coreutils}/bin/env -C ${cfg.workingDirectory} \
          HERMES_HOME=${cfg.stateDir}/.hermes ${cfg.package}/bin/hermes "$@"
      '')
      # Hermes Desktop's SSH connection runs `python3` on this host, and NixOS
      # has none on PATH by default.
      python3
    ];
  };
}

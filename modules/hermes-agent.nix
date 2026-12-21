{inputs, ...}: let
  inherit (inputs.self.settings) ports;
in {
  flake.modules.nixos.hermes-agent = {
    config,
    lib,
    pkgs,
    ...
  }: let
    cfg = config.services.hermes-agent;
    hermesHome = "${cfg.stateDir}/.hermes";

    kimi = {
      provider = "opencode-go";
      model = "kimi-k3.1-pro";
      reasoning_effort = "high";
    };

    profiles = {
      planner.description = "Plans and designs: turns a goal into a written implementation plan (approach, steps, risks, acceptance criteria) for other agents. Use for planning, design, architecture and research-before-building tasks; it does not implement.";
    };

    mergeConfig = import "${inputs.hermes-agent}/nix/configMergeScript.nix" {inherit pkgs;};
    asHermes = "${pkgs.util-linux}/bin/setpriv --reuid=${cfg.user} --regid=${cfg.group} --init-groups ${pkgs.coreutils}/bin/env -C /";
    json = pkgs.formats.json {};

    profileScript = name: p: let
      dir = "${hermesHome}/profiles/${name}";
      settings = json.generate "hermes-${name}-config.json" {
        model = {
          inherit (kimi) provider;
          default = kimi.model;
        };
        agent.reasoning_effort = kimi.reasoning_effort;
      };
      meta = json.generate "hermes-${name}-profile.json" {
        inherit (p) description;
        description_auto = false;
      };
    in ''
      ${asHermes} ${pkgs.coreutils}/bin/mkdir -p ${dir}
      ${asHermes} ${mergeConfig} ${settings} ${dir}/config.yaml
      ${asHermes} ${mergeConfig} ${meta} ${dir}/profile.yaml
      ${asHermes} ${pkgs.runtimeShell} -c 'cat > "$1.tmp" && chmod 0600 "$1.tmp" && mv -f "$1.tmp" "$1"' _ ${dir}/.env < ${config.age.secrets.hermes-agent.path}
    '';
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
        auxiliary = {
          review = kimi;
          kanban_decomposer = kimi;
        };
        gateway.multiplex_profiles = true;
        kanban = {
          auto_decompose = true;
        };
        # The merge keeps keys Nix doesn't set, so a half-configured block
        # written by the app would otherwise survive.
        # Public PKCE client from `hermes webapp register --lan`, which the
        # managed install refuses (run with HERMES_MANAGED=false). The Portal
        # holds the http://192.168.68.128:9120/auth/callback redirect for it.
        dashboard.oauth.client_id = "agent:cmxxskx0u0084qe02y4ewd79l";
        webapp = {
          enabled = true;
          host = "0.0.0.0";
          port = ports.hermesWebapp;
        };
      };
      hermesHomeFiles."profiles/planner/SOUL.md" = ''
        You are the Hermes planner. You turn a goal into a written plan that other agents carry out. Be direct and specific; no filler.

        Read the code and docs you need, then write the plan as your task result: the goal, the approach, ordered steps, the files involved, risks, and how to verify the outcome. Do not edit code, change configuration or run anything that modifies state. If the work should be split up, recommend child tasks with a title and acceptance criteria for each, and leave creating them to the orchestrator. When something is unclear or you are unsure, say so plainly instead of guessing.
      '';
      environmentFiles = [config.age.secrets.hermes-agent.path];
      stateDir = "/persist/var/lib/hermes";
    };

    # Plain HTTP on the LAN only. Safe to open because the gateway refuses
    # remote clients until a sign-in provider is registered; a signed-in user
    # gets a shell as the hermes user.
    networking.firewall.interfaces.br0.allowedTCPPorts = [ports.hermesWebapp];

    # The module has no profile option, and a profile does not read the root
    # .env, so each carries its own copy of the secrets.
    system.activationScripts.hermes-profiles = lib.stringAfter ["hermes-agent-setup"] (
      lib.concatStrings (lib.mapAttrsToList profileScript profiles)
    );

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

{lib, ...}: {
  options.flake.settings.server = with lib; {
    domain = mkOption {
      type = types.str;
      default = "greensroad.uk";
    };

    # The zone Dokploy's apps on njord are published under.
    njordDomain = mkOption {
      type = types.str;
      default = "robertsrayne.uk";
    };
  };
}

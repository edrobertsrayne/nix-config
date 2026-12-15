{lib, ...}: {
  options.flake.settings.server = with lib; {
    domain = mkOption {
      type = types.str;
      default = "greensroad.uk";
    };

    # MagicDNS suffix; Tailscale Services are <name>.<tailnet>.
    tailnet = mkOption {
      type = types.str;
      default = "dusky-bellatrix.ts.net";
    };

    # The zone Dokploy's apps on njord are published under.
    njordDomain = mkOption {
      type = types.str;
      default = "robertsrayne.uk";
    };
  };
}

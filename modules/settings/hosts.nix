{lib, ...}: {
  # The keys are also the host list lib.hostConfigs collects monitoring,
  # homepage tiles and tunnel names from, so every host needs an entry.
  options.flake.settings.hosts = with lib; {
    thor = {
      address = mkOption {
        type = types.str;
        default = "192.168.68.128";
      };
    };

    mimir = {
      address = mkOption {
        type = types.str;
        default = "192.168.68.129";
      };

      # podman's port publishing (soularr.nix) DNATs by destination IP and
      # bypasses networking.firewall, so it needs the concrete tailnet address
      # to bind to.
      tailnetAddress = mkOption {
        type = types.str;
        default = "100.84.179.61";
      };
    };

    heimdallr = {
      tailnetName = mkOption {
        type = types.str;
        default = "heimdallr";
      };
    };

    njord = {
      address = mkOption {
        type = types.str;
        default = "192.168.68.130";
      };
    };
  };
}

_: {
  flake.modules.nixos.auto-upgrade = {
    system.autoUpgrade = {
      enable = true;
      operation = "boot";
      flake = "github:edrobertsrayne/nix-config";
      flags = [];
      dates = "04:00";
      allowReboot = true;
      randomizedDelaySec = "30min";
    };
  };
}

_: {
  # aarch64 builder for heimdallr and its SD installer (modules/hosts/heimdallr,
  # modules/hosts/rpi5-installer).
  flake.modules.nixos.thor = _: {
    boot.binfmt.emulatedSystems = ["aarch64-linux"];
  };
}

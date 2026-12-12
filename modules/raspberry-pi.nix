{inputs, ...}: {
  # Shared by the heimdallr host and the rpi5-installer SD image. Users, ssh and
  # sudo stay out: heimdallr gets them from the impermanent `user`/`ssh` aspects,
  # which the installer cannot import (they declare environment.persistence).
  flake.modules.nixos.raspberry-pi = {pkgs, ...}: {
    imports = with inputs.self.modules.nixos; [
      avahi
      capslock
      home-manager
      locale
    ];

    # claude-code, pulled in via home-manager's `utilities`, is unfree.
    nixpkgs.config.allowUnfree = true;

    nix.settings.experimental-features = ["nix-command" "flakes"];

    # No herdr-core: its test suite requires a time namespace that the aarch64
    # QEMU builder does not provide, and the Pi needs no terminal multiplexer.
    environment.systemPackages = with pkgs; [wget curl vim tree htop devenv];

    # No password material on either system, so without autologin the HDMI
    # console is a hard lockout.
    services.getty.autologinUser = inputs.self.settings.user.username;
  };
}

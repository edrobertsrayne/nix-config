{inputs, ...}: {
  flake.modules.nixos.raspberry-pi = {pkgs, ...}: {
    imports = with inputs.self.modules.nixos; [
      avahi
      capslock
      home-manager
      locale
    ];

    nixpkgs.config.allowUnfree = true;

    nix.settings.experimental-features = ["nix-command" "flakes"];

    environment.systemPackages = with pkgs; [wget curl vim tree htop devenv];

    services.getty.autologinUser = inputs.self.settings.user.username;
  };
}

{inputs, ...}: let
  inherit (inputs.self.settings) user;
  inherit (user) username;
in {
  flake.nixosConfigurations.rpi5-installer = inputs.nixpkgs-rpi5.lib.nixosSystem {
    system = "aarch64-linux";
    modules = [
      inputs.self.modules.nixos.raspberry-pi
      (
        {
          lib,
          modulesPath,
          ...
        }: {
          imports = [(modulesPath + "/installer/sd-card/sd-image-aarch64.nix")];

          nixpkgs.hostPlatform = "aarch64-linux";
          system.stateVersion = "26.11";
          networking.hostName = "rpi5-installer";

          users.users = {
            ${username} = {
              isNormalUser = true;
              description = user.fullname;
              extraGroups = ["wheel"];
              openssh.authorizedKeys.keys = user.sshKeys;
            };
            root.openssh.authorizedKeys.keys = user.sshKeys;
          };
          security.sudo.wheelNeedsPassword = false;

          services = {
            openssh = {
              enable = true;
              settings = {
                PasswordAuthentication = false;
                PermitRootLogin = lib.mkForce "prohibit-password";
              };
            };

            tailscale = {
              enable = true;
              openFirewall = true;
            };
          };

          boot.supportedFilesystems.zfs = lib.mkForce false;
        }
      )
    ];
  };
}

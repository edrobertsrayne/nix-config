{inputs, ...}: let
  inherit (inputs.self.settings) user;
  inherit (user) username;
in {
  # Bootable SD image used only to run nixos-anywhere against heimdallr's NVMe.
  # Build with:
  #   nix build .#nixosConfigurations.rpi5-installer.config.system.build.sdImage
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
            # nixos-anywhere switches to root whenever it skips kexec. The
            # installed system keeps root login disabled; this is installer-only.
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

            # No authKeyFile: tailscaled runs but stays logged out until a
            # human runs `tailscale up` on the console.
            tailscale = {
              enable = true;
              openFirewall = true;
            };
          };

          # profiles/base.nix (pulled in by sd-image-aarch64.nix) enables ZFS
          # by default; the Pi has no pool and it would pull in a kernel
          # module build for nothing.
          boot.supportedFilesystems.zfs = lib.mkForce false;
        }
      )
    ];
  };
}

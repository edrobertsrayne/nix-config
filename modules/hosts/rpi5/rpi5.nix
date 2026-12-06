{inputs, ...}: let
  inherit (inputs.self.settings) user;
  inherit (user) username;
in {
  # Bootstrap image only - no agenix/impermanence, so this does NOT use
  # flake.lib.mkNixosSystem (which pulls `common` -> agenix-backed passwords +
  # tailscale authkey). Replace with a proper host once the Pi is confirmed
  # working.
  #
  # Thor's nixpkgs pin predates Pi 5 support in sd-image-aarch64.nix, so this
  # image intentionally uses a separate, newer pin.
  flake.nixosConfigurations.rpi5 = inputs.nixpkgs-rpi5.lib.nixosSystem {
    system = "aarch64-linux";
    modules = [
      inputs.self.modules.nixos.home-manager
      inputs.self.modules.nixos.avahi
      inputs.self.modules.nixos.locale
      inputs.self.modules.nixos.capslock
      (
        {
          pkgs,
          lib,
          modulesPath,
          ...
        }: {
          imports = [(modulesPath + "/installer/sd-card/sd-image-aarch64.nix")];

          nixpkgs.hostPlatform = "aarch64-linux";
          # claude-code (pulled in via home-manager's `utilities`) is unfree.
          # modules/nix.nix normally sets this but isn't imported here.
          nixpkgs.config.allowUnfree = true;

          system.stateVersion = "25.05";

          nix.settings.experimental-features = ["nix-command" "flakes"];

          # profiles/base.nix (pulled in by sd-image-aarch64.nix) enables ZFS
          # by default; the Pi has no pool and it would pull in a kernel
          # module build for nothing.
          boot.supportedFilesystems.zfs = lib.mkForce false;

          # No herdr-core: its test suite requires a time namespace that the
          # aarch64 QEMU builder does not provide, and the bootstrap needs no
          # terminal multiplexer.
          environment.systemPackages = with pkgs; [wget curl vim tree htop devenv];

          users = {
            mutableUsers = false;
            users = {
              ${username} = {
                isNormalUser = true;
                description = user.fullname;
                extraGroups = ["wheel"];
                openssh.authorizedKeys.keys = user.sshKeys;
                # The hash is decrypted from Thor's user-password.age and
                # injected into the firmware partition at image build time.
                hashedPasswordFile = "/boot/firmware/user-password.hash";
              };
            };
          };

          # Match Thor's passwordless sudo for wheel; the console itself now
          # requires the user's password.
          security.sudo.wheelNeedsPassword = false;

          services = {
            openssh = {
              enable = true;
              settings = {
                PasswordAuthentication = false;
                PermitRootLogin = "no";
              };
            };

            tailscale = {
              enable = true;
              authKeyFile = "/boot/firmware/tailscale.key";
              extraUpFlags = ["--ssh"];
              openFirewall = true;
            };
          };

          # sd-image.nix mounts this noauto. The password hash, Tailscale auth
          # key and Wi-Fi config are read from here. `options` is a listOf str
          # and merges by concatenation, so mkForce is required to actually
          # drop "noauto". neededForBoot makes the hash available before the
          # users activation script runs.
          fileSystems."/boot/firmware" = {
            options = lib.mkForce ["nofail"];
            neededForBoot = true;
          };
          boot.initrd.supportedFilesystems = ["vfat"];

          networking = {
            hostName = "rpi5";
            firewall = {
              trustedInterfaces = ["tailscale0"];
              allowedTCPPorts = [22];
            };
            # wpa_supplicant.conf syntax. This file is a local secret injected
            # into the image and must exist even if empty (ethernet only) -
            # systemd fails a unit whose bind-mounted source is missing.
            wireless = {
              enable = true;
              extraConfigFiles = ["/boot/firmware/wifi.conf"];
            };
          };
        }
      )
    ];
  };
}

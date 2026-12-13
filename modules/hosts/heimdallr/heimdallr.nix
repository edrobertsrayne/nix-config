{inputs, ...}: {
  flake.nixosConfigurations.heimdallr = inputs.nixos-raspberrypi.lib.nixosSystem {
    specialArgs = inputs;
    modules = [
      inputs.agenix.nixosModules.default
      inputs.disko.nixosModules.disko
      inputs.impermanence.nixosModules.impermanence
      inputs.nixos-raspberrypi.nixosModules.raspberry-pi-5.base
      inputs.nixos-raspberrypi.nixosModules.raspberry-pi-5.wireless
      # No page-size-16k: it rebuilds ~300 packages and nothing here links
      # system jemalloc. Add it before running anything that does.
      inputs.self.modules.nixos.interfaces
      inputs.self.modules.nixos.heimdallr
    ];
  };

  flake.modules.nixos.heimdallr = _: {
    imports =
      [./_rollback.nix]
      ++ (with inputs.self.modules.nixos; [
        raspberry-pi

        alertmanager
        alertmanager-ntfy
        alloy
        auto-upgrade
        blocky
        grafana
        heimdallr-backup
        loki
        n8n
        networking
        nix
        nix-gc
        node-exporter
        ntfy
        persistence
        postgresql
        prometheus
        server
        ssh
        tailscale
        user
      ]);

    # The flake's nixConfig substituter only applies to flake CLI calls, not
    # to the nightly nixos-upgrade, which would otherwise build the vendor
    # kernel from source on the Pi.
    nix.settings = {
      extra-substituters = ["https://nixos-raspberrypi.cachix.org"];
      extra-trusted-public-keys = [
        "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
      ];
    };

    # Postgres and n8n's published port bind the tailnet address, which may not
    # exist yet when they start; without this Postgres would come up listening
    # on localhost only.
    boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;

    networking.hostName = "heimdallr";
    system.stateVersion = "26.11";

    boot = {
      loader.raspberry-pi.bootloader = "kernel";
      initrd.systemd.enable = true;
      extraModprobeConfig = "options cfg80211 ieee80211_regdom=GB";
    };

    # agenix reads the host key from here in stage 1.
    fileSystems."/persist".neededForBoot = true;

    services = {
      btrfs.autoScrub = {
        enable = true;
        interval = "monthly";
        fileSystems = ["/"];
      };
      fstrim.enable = true;
    };

    networking.wireless.iwd.enable = true;
    environment.persistence."/persist".directories = [
      {
        directory = "/var/lib/iwd";
        mode = "0700";
      }
    ];

    hardware = {
      wirelessRegulatoryDatabase = true;
      raspberry-pi.wireless.brcmfmac-options.enable = true;
    };
  };
}

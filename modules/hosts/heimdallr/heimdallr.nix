{inputs, ...}: {
  flake.nixosConfigurations.heimdallr = inputs.nixpkgs.lib.nixosSystem {
    specialArgs = inputs;
    modules = [
      inputs.agenix.nixosModules.default
      inputs.disko.nixosModules.disko
      inputs.impermanence.nixosModules.impermanence
      inputs.nixos-hardware.nixosModules.raspberry-pi-5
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
        cloudflared-heimdallr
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

    # Postgres and n8n's published port bind the tailnet address, which may not
    # exist yet when they start; without this Postgres would come up listening
    # on localhost only.
    boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;

    networking.hostName = "heimdallr";
    system.stateVersion = "26.11";

    nixpkgs.hostPlatform = "aarch64-linux";

    # U-Boot cannot read NVMe, so the SD card carries all boot files and only
    # root lives on the NVMe.
    hardware.raspberry-pi.firmware = {
      enable = true;
      uboot.enable = true;
      path = "/boot";
    };

    boot = {
      loader.generic-extlinux-compatible.configurationLimit = 10;
      # The Pi has no TPM, and the Pi kernel has no tpm-crb for the initrd to load.
      initrd.systemd.tpm2.enable = false;
      # The brcmfmac options are Raspberry Pi OS's rpi-brcmfmac.conf: its
      # firmware roaming and WPA handshake offload drop connections.
      extraModprobeConfig = ''
        options cfg80211 ieee80211_regdom=GB
        options brcmfmac roamoff=1 feature_disable=0x282000
      '';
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

    hardware.wirelessRegulatoryDatabase = true;
  };
}

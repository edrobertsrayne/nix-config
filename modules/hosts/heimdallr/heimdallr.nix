{inputs, ...}: {
  # Raspberry Pi firmware loads the kernel directly from the FIRMWARE partition,
  # so this never depends on U-Boot's NVMe support. Not `common`: its herdr-core
  # fails under the aarch64 QEMU builder, and nothing here needs alloy or
  # node-exporter yet. Install with docs/heimdallr.md.
  flake.nixosConfigurations.heimdallr = inputs.nixos-raspberrypi.lib.nixosSystem {
    specialArgs = inputs;
    modules = [
      inputs.agenix.nixosModules.default
      inputs.disko.nixosModules.disko
      inputs.impermanence.nixosModules.impermanence
      inputs.nixos-raspberrypi.nixosModules.raspberry-pi-5.base
      inputs.nixos-raspberrypi.nixosModules.raspberry-pi-5.wireless
      # Not raspberry-pi-5.page-size-16k: the vendor kernel's 16K pages break
      # stock jemalloc, but swapping it rebuilds ~300 packages under QEMU and
      # nothing on this host links system jemalloc. Add it before running
      # anything that does (redis, postgres, ...).
      inputs.self.modules.nixos.interfaces
      inputs.self.modules.nixos.heimdallr
    ];
  };

  flake.modules.nixos.heimdallr = {config, ...}: {
    imports =
      [./_rollback.nix]
      ++ (with inputs.self.modules.nixos; [
        raspberry-pi

        networking
        nix
        persistence
        ssh
        tailscale
        user
      ]);

    networking.hostName = "heimdallr";
    system.stateVersion = "26.11";

    boot = {
      loader.raspberry-pi.bootloader = "kernel";
      initrd.systemd.enable = true;
      # Without a compiled-in regdomain the radio stays in the restrictive
      # world domain and may not offer the 5GHz channels the AP uses.
      extraModprobeConfig = "options cfg80211 ieee80211_regdom=GB";
    };

    # Needed in stage 1: agenix reads the host key from here, and impermanence
    # requires it on every persistent store.
    fileSystems."/persist".neededForBoot = true;

    services = {
      btrfs.autoScrub = {
        enable = true;
        interval = "monthly";
        fileSystems = ["/"];
      };
      fstrim.enable = true;
    };

    # The DHCP client for wlan0 is networkd's default wireless-client network.
    networking.wireless = {
      enable = true;
      secretsFile = config.age.secrets.wifi.path;
      extraConfig = "country=GB";
      # The passphrase is read from the secrets file as `psk_wifibobs=...`.
      networks.Wifibobs.pskRaw = "ext:psk_wifibobs";
    };
    hardware = {
      wirelessRegulatoryDatabase = true;
      raspberry-pi.wireless.brcmfmac-options.enable = true;
    };
    age.secrets.wifi.file = ../../../secrets/wifi.age;
  };
}

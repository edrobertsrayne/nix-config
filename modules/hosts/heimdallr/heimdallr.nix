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

    networking.wireless = {
      enable = true;
      secretsFile = config.age.secrets.wifi.path;
      extraConfig = "country=GB";
      # The secret holds the raw 64-hex PSK for this exact SSID, not a passphrase.
      networks.Wifibobs = {
        pskRaw = "ext:psk_wifibobs";
        # No FT-* (802.11r): the Pi's FT handshake with the AP is rejected.
        authProtocols = ["WPA-PSK" "SAE"];
      };
    };
    hardware = {
      wirelessRegulatoryDatabase = true;
      raspberry-pi.wireless.brcmfmac-options.enable = true;
    };
    age.secrets.wifi = {
      file = ../../../secrets/wifi.age;
      # wpa_supplicant runs as its own user and cannot read a root-only file.
      owner = "wpa_supplicant";
    };
  };
}

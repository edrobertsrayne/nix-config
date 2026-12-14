{inputs, ...}: {
  # Runs on mimir (a microvm), not thor: the stack needs Mullvad exit-node
  # traffic.
  flake.modules.nixos.downloads.imports = with inputs.self.modules.nixos; [
    bazarr
    lidarr
    prowlarr
    radarr
    sabnzbd
    slskd
    sonarr
    soularr
    transmission
  ];
}

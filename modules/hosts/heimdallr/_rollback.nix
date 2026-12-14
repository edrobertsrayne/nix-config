{
  config,
  pkgs,
  utils,
  ...
}: let
  rootDevice = config.fileSystems."/".device;
  deviceUnit = "${utils.escapeSystemdPath rootDevice}.device";
in {
  # Fail-open like thor's rollback: a failure boots a stale root instead of
  # stranding the Pi in the initrd. The new root is made before the old one is
  # deleted so a failure never leaves /rootfs missing.
  boot.initrd.systemd.services.rollback-root = {
    after = [deviceUnit];
    requires = [deviceUnit];
    before = ["sysroot.mount"];
    wantedBy = ["initrd.target"];
    unitConfig.DefaultDependencies = "no";
    serviceConfig.Type = "oneshot";
    path = with pkgs; [btrfs-progs util-linux coreutils gnused];
    script = ''
      MNT=$(mktemp -d)
      mount -o subvol=/ ${rootDevice} "$MNT"
      trap 'umount "$MNT"; rmdir "$MNT"' EXIT

      btrfs subvolume snapshot "$MNT/rootfs-blank" "$MNT/rootfs-new"

      # btrfs can't delete a subvolume that still holds nested ones.
      btrfs subvolume list -o "$MNT/rootfs" | sed 's/.* path //' | sort -r |
        while read -r sub; do
          btrfs subvolume delete "$MNT/$sub"
        done
      btrfs subvolume delete "$MNT/rootfs"
      mv "$MNT/rootfs-new" "$MNT/rootfs"
    '';
  };
}

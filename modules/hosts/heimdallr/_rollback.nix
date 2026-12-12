{
  config,
  pkgs,
  utils,
  ...
}: let
  rootDevice = config.fileSystems."/".device;
  deviceUnit = "${utils.escapeSystemdPath rootDevice}.device";
in {
  # Reset root to the blank snapshot disko took at format time, on every boot
  # (systemd stage-1 initrd).
  #
  # Fail-open by design, like thor's rollback: nothing depends on this unit, so
  # a failure boots a stale root rather than a Pi with no shell in an initrd
  # emergency target. Detect with `journalctl -b -u rollback-root` or a /canary
  # file. The fresh root is created before the old one is deleted, so a failure
  # part-way never leaves /rootfs missing.
  boot.initrd.systemd.services.rollback-root = {
    after = [deviceUnit];
    requires = [deviceUnit];
    before = ["sysroot.mount"];
    wantedBy = ["initrd.target"];
    unitConfig.DefaultDependencies = "no";
    serviceConfig.Type = "oneshot";
    path = [pkgs.btrfs-progs pkgs.util-linux];
    script = ''
      MNT=$(mktemp -d)
      mount -o subvol=/ ${rootDevice} "$MNT"
      trap 'umount "$MNT"; rmdir "$MNT"' EXIT

      btrfs subvolume snapshot "$MNT/rootfs-blank" "$MNT/rootfs-new"

      # systemd creates nested subvolumes (e.g. /var/lib/machines); btrfs can't
      # delete a subvolume that still holds any, so remove children first.
      btrfs subvolume list -o "$MNT/rootfs" | sed 's/.* path //' | sort -r |
        while read -r sub; do
          btrfs subvolume delete "$MNT/$sub"
        done
      btrfs subvolume delete "$MNT/rootfs"
      mv "$MNT/rootfs-new" "$MNT/rootfs"
    '';
  };
}

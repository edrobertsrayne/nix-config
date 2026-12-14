_: {
  flake.modules.nixos.heimdallr = {
    disko.devices = {
      disk.sd = {
        type = "disk";
        # Destructive: nixos-anywhere erases this disk before installation.
        device = "/dev/mmcblk0";
        content = {
          type = "gpt";
          partitions.FIRMWARE = {
            type = "0700";
            attributes = [0];
            size = "100%";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = ["noatime" "umask=0077"];
            };
          };
        };
      };

      disk.nvme0 = {
        type = "disk";
        # Destructive: nixos-anywhere erases this disk before installation.
        device = "/dev/nvme0n1";
        content = {
          type = "gpt";
          partitions = {
            # Unused: kept so installed hosts still match this layout.
            FIRMWARE = {
              priority = 1;
              type = "0700";
              size = "1024M";
            };

            system = {
              priority = 2;
              type = "8305";
              size = "100%";
              content = {
                type = "btrfs";
                extraArgs = ["-f"];
                # Blank snapshot for _rollback.nix; guarded because disko re-runs hooks.
                postCreateHook = ''
                  MNTPOINT=$(mktemp -d)
                  mount "$device" "$MNTPOINT" -o subvol=/
                  trap 'umount "$MNTPOINT"; rm -rf "$MNTPOINT"' EXIT
                  [ -e "$MNTPOINT/rootfs-blank" ] || btrfs subvolume snapshot -r "$MNTPOINT/rootfs" "$MNTPOINT/rootfs-blank"
                '';
                subvolumes = {
                  "/rootfs" = {
                    mountpoint = "/";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                  "/nix" = {
                    mountpoint = "/nix";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                  "/persist" = {
                    mountpoint = "/persist";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                  "/home" = {
                    mountpoint = "/home";
                    mountOptions = ["compress=zstd" "noatime"];
                  };
                };
              };
            };
          };
        };
      };
    };
  };
}

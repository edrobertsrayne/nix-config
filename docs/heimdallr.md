# heimdallr (Raspberry Pi 5) installation

`heimdallr` is the installed host. Root is on `/dev/nvme0n1` and the boot files
are on the SD card (`/dev/mmcblk0`); Disko erases both disks on every
installation. `rpi5-installer` is the image used to run the installation; it is
not the running system.

Like thor, heimdallr's root is reset on every boot: `/` is a fresh snapshot of
the `rootfs-blank` Btrfs subvolume that Disko took at format time, and state
lives in `/persist` (see `modules/persistence.nix`). Tailscale and Wi-Fi
credentials are agenix secrets.

The Pi boots firmware, then U-Boot, then extlinux, all from the FAT partition
on the SD card mounted at `/boot`. U-Boot cannot read NVMe, so the SD card must
stay in the Pi. Generations can be chosen from the extlinux menu on the serial
console.

## 1. Check the EEPROM boot order

The SD card must come before the NVMe, which the default order (`0xf41`) and
`0xf461` both satisfy. Boot order is read right to left, so `0xf461` tries SD,
then NVMe, then USB.

```bash
sudo nix shell nixpkgs#libraspberrypi -c vcgencmd bootloader_config | grep BOOT_ORDER
```

## 2. Write the installer USB stick

The SD card is an installation target, so the installer boots from USB.

```bash
nix build .#nixosConfigurations.rpi5-installer.config.system.build.sdImage
zstd -d result/sd-image/*.img.zst -o /tmp/rpi5-installer.img
```

Write `/tmp/rpi5-installer.img` to a USB stick, insert it, remove the SD card
if it holds an old installation, put an empty SD card in, and boot the Pi. The
installer accepts SSH as `ed` or `root` on port 22 using the keys in
`modules/settings/user.nix`. Root login is key-only and exists solely because
`nixos-anywhere` switches to root when it skips kexec.

The installer runs `tailscaled` but has no auth key, so it stays logged out.
Run `sudo tailscale up` manually if the installer needs tailnet access.

## 3. Provision the host key

agenix decrypts at boot using heimdallr's SSH host key, so the key must exist
on `/persist` before first boot. It is recorded as a recipient in
`secrets/secrets.nix`; the private half lives only outside the repository at
`~/.local/share/heimdallr-bootstrap/persist/etc/ssh/ssh_host_ed25519_key`. If it
is lost, generate a new one, replace the `heimdallr` entry in `secrets.nix`, and
re-key `tailscale.age`.

## 4. Build and install

From thor, or any workstation with an aarch64 builder, in this repository.
Reach the installer by its tailnet name or address (`sudo tailscale up` on it
first, see step 2); `rpi5-installer.local` also works if mDNS does. Reflashing
gives it a new SSH host key, so clear the old one first:

```bash
ssh-keygen -R <installer address>
ssh -o StrictHostKeyChecking=accept-new root@<installer address> 'hostname; lsblk -d -o NAME,SIZE,MODEL'
```

Check the output shows the installer, the NVMe and `mmcblk0` before continuing;
the next steps erase `/dev/nvme0n1` and `/dev/mmcblk0`.

```bash
nix build .#nixosConfigurations.heimdallr.config.system.build.toplevel --accept-flake-config

nix run github:nix-community/nixos-anywhere -- \
  --flake .#heimdallr \
  --target-host root@<installer address> \
  --extra-files ~/.local/share/heimdallr-bootstrap \
  --build-on local \
  --phases disko,install
```

Build locally, not with `--build-on remote`: the installer has no builder to
spare. The Raspberry Pi kernel from nixos-hardware is in no binary cache, so
the first build compiles it under QEMU on thor, which takes hours. thor needs
`boot.binfmt.emulatedSystems` for aarch64 (`modules/hosts/thor/binfmt.nix`).
The nightly auto-upgrade rebuilds the kernel on the Pi itself whenever the
nixos-hardware pin moves it.

`--phases disko,install` skips kexec and the automatic reboot, both of which
need special handling on the Pi. This command is destructive.

After it finishes:

```bash
ssh root@<installer address> poweroff
```

Remove the USB stick, power the Pi on, and confirm where each filesystem came
from:

```bash
findmnt -n -o SOURCE,FSTYPE,OPTIONS /
findmnt -n -o SOURCE,FSTYPE,OPTIONS /boot
lsblk -f /dev/nvme0n1
```

`/` should be `nvme0n1p2[/rootfs]` on Btrfs; `/boot` should be `mmcblk0p1` on
VFAT.

Then check the host-specific pieces over `ssh ed@heimdallr`. The host key is new,\nso `ssh-keygen -R` the old address if SSH complains:

```bash
findmnt /persist                       # mounted from the `persist` subvolume
journalctl -b -u rollback-root         # the boot-time root reset ran cleanly
sudo touch /canary && sudo reboot      # /canary must be gone afterwards
tailscale status                       # joined as `heimdallr` via the agenix key
sudo iwctl station wlan0 show                # connected to the Wi-Fi network
```

## 5. Wi-Fi

No network or credentials are in the repository. After a fresh install, join one
by hand over ethernet or Tailscale:

```bash
sudo iwctl station wlan0 scan
sudo iwctl station wlan0 connect Wifibobs   # prompts for the passphrase
```

iwd stores the network in `/var/lib/iwd`, which is persisted, so the Pi
reconnects on its own after every reboot. `sudo iwctl known-networks list` and
`sudo iwctl known-networks <name> forget` manage the saved ones.

If `tailscale status` shows logged out, the auth key in `secrets/tailscale.age`
is expired or single-use: run `sudo tailscale up --ssh` from the console, then
replace the key. Delete the installer's stale node in the Tailscale admin
console either way.

If the installation fails to boot, boot the installer from the USB stick and
rerun the installation.

## Migrating an installed heimdallr

For a heimdallr installed before the move from `nixos-raspberrypi` to
`nixos-hardware`, which boots from the NVMe `FIRMWARE` partition. Do this in
place instead of reinstalling:

1. Format the SD card and mount it at `/boot`:
   ```bash
   sudo parted -s /dev/mmcblk0 mklabel gpt mkpart disk-sd-FIRMWARE fat32 1MiB 100% set 1 msftdata on
   sudo mkfs.vfat -n FIRMWARE /dev/mmcblk0p1
   sudo mkdir -p /boot && sudo mount /dev/mmcblk0p1 /boot
   ```
   The partition name must be `disk-sd-FIRMWARE`: `/boot` is mounted by
   partlabel. The bootloader installs before the new `fileSystems` entry mounts, so the SD
   card must already be at `/boot` when the deploy runs.
2. From thor, build on heimdallr and deploy:
   `nixos-rebuild boot --flake .#heimdallr --build-host ed@heimdallr --target-host ed@heimdallr --sudo`
3. `boot` does not run activation scripts, so the firmware, U-Boot and
   `config.txt` do not reach the SD card. Install them by hand from the new
   system the deploy printed:
   ```bash
   grep -o '/nix/store/[^ ]*install-rpi-firmware' <new system>/activate | sort -u
   sudo <that path>/bin/install-rpi-firmware /boot
   ls /boot   # u-boot.bin and config.txt must be there
   ```
   Then reboot. The SD card is first in the boot order, so it wins over the old
   firmware partition on the NVMe.
4. Once it boots from the SD card, wipe the old firmware partition
   (`sudo wipefs -a /dev/nvme0n1p1`) so the Pi cannot fall back to a stale
   generation. The partition itself stays, to keep the layout in `disko.nix`.

## 6. Monitoring stack

heimdallr runs Prometheus, Alertmanager, Loki, Grafana, ntfy, n8n, a second
blocky and the Postgres that holds both blockies' query log. thor's nginx
proxies the web UIs over the tailnet.

Give heimdallr's Wi-Fi address a DHCP reservation on the router, and list it as
the router's secondary DNS server, so devices outside the tailnet use it when
thor is down.

### Moving n8n and Grafana from thor

Only n8n and Grafana carry state worth keeping; Prometheus, Loki and ntfy start
empty. Deploy heimdallr first, then, with the units stopped on both hosts:

```bash
# on thor
sudo systemctl stop n8n grafana
# on heimdallr
sudo systemctl stop docker-n8n grafana
# from thor
sudo rsync -aHAX /persist/var/lib/private/n8n/.n8n/ root@heimdallr:/persist/var/lib/n8n/
sudo rsync -aHAX /srv/grafana/ root@heimdallr:/persist/var/lib/grafana/
# on heimdallr: the uids differ between hosts
sudo chown -R grafana:grafana /persist/var/lib/grafana
sudo chown -R 1000:1000 /persist/var/lib/n8n
sudo systemctl start docker-n8n grafana
```

Then `nixos-rebuild test` on thor, which drops the services and adds the
vhosts.

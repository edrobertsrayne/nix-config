# heimdallr (Raspberry Pi 5) installation

`heimdallr` is the installed host. Its only disk is `/dev/nvme0n1`, and Disko
erases the whole disk on every installation. `rpi5-installer` is the SD image
used to run the installation; it is not the running system.

Like thor, heimdallr's root is reset on every boot: `/` is a fresh snapshot of
the `rootfs-blank` Btrfs subvolume that Disko took at format time, and state
lives in `/persist` (see `modules/persistence.nix`). Tailscale and Wi-Fi
credentials are agenix secrets.

The Pi boots with its firmware directly loading the kernel from the NVMe
`FIRMWARE` partition. It does not use U-Boot, so there is no SD card dependency
after installation.

## 1. Enable NVMe boot in the EEPROM

From an existing Raspberry Pi OS or NixOS installation on the Pi:

```bash
sudo nix shell nixpkgs#raspberrypi-eeprom -c rpi-eeprom-config --edit
```

Set the EEPROM configuration and reboot:

```ini
BOOT_ORDER=0xf416
```

Add `PCIE_PROBE=1` as well when using a non-HAT+ M.2 adapter.

## 2. Write the installer SD card

```bash
nix build .#nixosConfigurations.rpi5-installer.config.system.build.sdImage
zstd -d result/sd-image/*.img.zst -o /tmp/rpi5-installer.img
```

Write `/tmp/rpi5-installer.img` to the SD card, insert it, and boot the Pi. The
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

Check the output shows the installer and the NVMe before continuing; the next
steps erase `/dev/nvme0n1`.

```bash
nix build .#nixosConfigurations.heimdallr.config.system.build.toplevel --accept-flake-config

nix run github:nix-community/nixos-anywhere -- \
  --flake .#heimdallr \
  --target-host root@<installer address> \
  --extra-files ~/.local/share/heimdallr-bootstrap \
  --build-on local \
  --phases disko,install
```

Build locally, not with `--build-on remote`: the vendor kernel comes from the
`nixos-raspberrypi` binary cache, which is enabled by the flake's `nixConfig`
here but not on the installer, so a remote build could compile the kernel from
source. The first build runs about 100 derivations under QEMU. thor needs
`boot.binfmt.emulatedSystems` for aarch64 (`modules/hosts/thor/binfmt.nix`).

`--phases disko,install` skips kexec and the automatic reboot, both of which
need special handling on the Pi. This command is destructive.

After it finishes:

```bash
ssh root@<installer address> poweroff
```

Remove the SD card, power the Pi on, and confirm both filesystems came from
NVMe:

```bash
findmnt -n -o SOURCE,FSTYPE,OPTIONS /
findmnt -n -o SOURCE,FSTYPE,OPTIONS /boot/firmware
lsblk -f /dev/nvme0n1
```

`/` should be `nvme0n1p2[/rootfs]` on Btrfs; `/boot/firmware` should be
`nvme0n1p1` on VFAT.

Then check the host-specific pieces over `ssh ed@heimdallr`. The host key is new,\nso `ssh-keygen -R` the old address if SSH complains:

```bash
findmnt /persist                       # mounted from the `persist` subvolume
journalctl -b -u rollback-root         # the boot-time root reset ran cleanly
sudo touch /canary && sudo reboot      # /canary must be gone afterwards
tailscale status                       # joined as `heimdallr` via the agenix key
sudo iwctl station wld0 show                # connected to the Wi-Fi network
```

## 5. Wi-Fi

No network or credentials are in the repository. After a fresh install, join one
by hand over ethernet or Tailscale:

```bash
sudo iwctl station wld0 scan
sudo iwctl station wld0 connect Wifibobs   # prompts for the passphrase
```

iwd stores the network in `/var/lib/iwd`, which is persisted, so the Pi
reconnects on its own after every reboot. `sudo iwctl known-networks list` and
`sudo iwctl known-networks <name> forget` manage the saved ones.

If `tailscale status` shows logged out, the auth key in `secrets/tailscale.age`
is expired or single-use: run `sudo tailscale up --ssh` from the console, then
replace the key. Delete the installer's stale node in the Tailscale admin
console either way.

If the NVMe installation fails to boot, reinsert the installer SD card and rerun
the installation. The EEPROM still permits SD boot as its second choice.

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

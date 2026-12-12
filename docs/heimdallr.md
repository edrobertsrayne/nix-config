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
re-key `tailscale.age` and `wifi.age`.

## 4. Install over SSH

From the workstation holding this repository:

```bash
nix run github:nix-community/nixos-anywhere -- \
  --flake .#heimdallr \
  --target-host root@rpi5-installer.local \
  --extra-files ~/.local/share/heimdallr-bootstrap \
  --build-on remote \
  --phases disko,install
```

Use the Pi's IP address instead of `rpi5-installer.local` if mDNS is unavailable.
`--phases disko,install` skips kexec and the automatic reboot, both of which
need special handling on the Pi. This command is destructive.

After it finishes:

```bash
ssh ed@rpi5-installer.local sudo poweroff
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

Then check the host-specific pieces over `ssh ed@heimdallr.local`:

```bash
findmnt /persist                       # mounted from the `persist` subvolume
journalctl -b -u rollback-root         # the boot-time root reset ran cleanly
sudo touch /canary && sudo reboot      # /canary must be gone afterwards
tailscale status                       # joined the tailnet via the agenix key
iw dev wlan0 link                      # associated with the Wi-Fi network
```

If the NVMe installation fails to boot, reinsert the installer SD card and rerun
the installation. The EEPROM still permits SD boot as its second choice.

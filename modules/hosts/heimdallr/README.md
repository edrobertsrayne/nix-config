# heimdallr

Raspberry Pi 5 that runs the monitoring stack so alerts still arrive when thor
is down.

## Role

- Prometheus, Alertmanager (to ntfy), Loki, Grafana, ntfy and n8n.
- A second blocky DNS server, and the Postgres holding both blockies' query
  log. Postgres listens on localhost and is published as the Tailscale
  Service `svc:postgres` (raw TCP), which thor's blocky connects to.
- Its own Cloudflare tunnel (`cloudflared.nix`) publishes Grafana, ntfy
  and n8n directly, so they work when thor is down. Their `CNAME`s are owned
  by `cloudflared-heimdallr-dns`, which syncs them from `tunnel.ingress` at
  boot and whenever it changes, deleting any it drops. They override the
  wildcard that points at thor's tunnel; don't edit them in the dashboard.
  blocky leaves these names out of its split-horizon answers, so tailnet
  clients use the tunnel too (behind Access).
- Grafana, n8n and Prometheus are also Tailscale Services at
  `https://<name>.<tailnet>.ts.net`, without Access, from whichever host
  declares them in `tailnet.services`. The tailnet policy must auto-approve
  `tag:server` hosts for them and grant members access.
- thor's nginx still has vhosts for these (`proxy.nix`, imported on thor),
  though blocky no longer points anything at them.
- Give it a DHCP reservation on the router and list it as the router's
  secondary DNS, so devices off the tailnet still resolve when thor is down.

## Boot and storage

- Firmware, U-Boot and extlinux all live on the SD card, mounted at `/boot`.
  U-Boot cannot read NVMe, so the SD card must stay in the Pi. Root is on
  `/dev/nvme0n1` (Btrfs, `disko.nix`). The EEPROM boot order must try SD before
  NVMe (the default `0xf41` and `0xf461` both do).
- Root is reset to the `rootfs-blank` subvolume every boot
  (`_rollback.nix`); state is in `/persist`. agenix reads the host key from
  `/persist` in stage 1.
- Boot generations can be picked from the extlinux menu on the serial console.
- Wi-Fi is iwd with no network in the repo. Join once by hand with `iwctl`; it
  is saved in the persisted `/var/lib/iwd`. The brcmfmac options in
  `heimdallr.nix` copy Raspberry Pi OS's, because roaming and handshake
  offload drop connections.

## Installing

Disko erases both the NVMe and the SD card, so check which machine you are on.

1. Build `rpi5-installer` (`system.build.sdImage`) and write it to a **USB
   stick**; the SD card is an install target. Boot with an empty SD card in.
2. The host key must exist in `/persist/etc/ssh` before first boot. Its public
   half is the `heimdallr` recipient in `secrets/secrets.nix`; the private half
   is kept outside the repo in `~/.local/share/heimdallr-bootstrap`. If it is
   lost, make a new one, update `secrets.nix` and re-key `tailscale.age`.
3. From thor, install with `nixos-anywhere --build-on local --phases
   disko,install --extra-files ~/.local/share/heimdallr-bootstrap`. Build
   locally, not on the installer. The first build compiles the Pi kernel under
   QEMU and takes hours. `--phases disko,install` skips kexec and the
   automatic reboot, which the Pi cannot do.
4. Power off, remove the USB stick, boot, and confirm `/` is on NVMe and
   `/boot` is on the SD card.
5. Join Wi-Fi with `iwctl`. If Tailscale shows logged out, the auth key in
   `secrets/tailscale.age` is expired or single-use: run
   `sudo tailscale up --ssh` and replace the key. Delete the installer's stale
   node in the Tailscale admin console.

If it fails to boot, boot the installer from USB and repeat. After a reinstall
the SSH host key changes, so `ssh-keygen -R` the old one.

## Deploying

thor's rebuild does not build heimdallr. Deploy with
`nixos-rebuild switch --flake .#heimdallr --target-host ed@heimdallr --sudo`
from thor, or let the nightly auto-upgrade take `main`. The Pi rebuilds its
own kernel whenever the nixos-hardware pin moves it.

## Backups

`backup.nix` copies n8n, Grafana and ntfy state to thor's restic REST server
nightly at 03:00 (see the thor README). Prometheus metrics, Loki logs and the
blocky query log are not backed up.

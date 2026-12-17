# heimdallr

Raspberry Pi 5 that runs the monitoring stack so alerts still arrive when thor
is down.

## Role

- Prometheus, Alertmanager (to ntfy), Loki, Grafana, ntfy and n8n.
- A second blocky DNS server, and the Postgres holding both blockies' query
  log. Postgres listens on localhost and is published as the Tailscale
  Service `svc:postgres` (raw TCP). Both blockies connect to it there;
  Grafana uses localhost.
- Its own Cloudflare tunnel publishes Grafana, ntfy and n8n, so alerts and
  dashboards are reachable when thor is down.
- Prometheus, Alertmanager, Loki, Grafana, ntfy and n8n are Tailscale
  Services. Alloy on every host pushes to `svc:loki`. The alert path
  (Prometheus and the Loki ruler to Alertmanager, Alertmanager to ntfy) and
  Grafana's datasources stay on localhost, so alerts do not depend on
  tailscaled.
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

## Reinstalling

Boot the stock NixOS aarch64 SD image from a USB stick and install with
nixos-anywhere. Things the code cannot tell you:

- Disko erases both the NVMe and the SD card.
- The Pi cannot kexec or reboot itself, so use `--phases disko,install`.
- The host key must exist in `/persist/etc/ssh` before first boot, passed with
  `--extra-files ~/.local/share/heimdallr-bootstrap` (outside the repo). Its
  public half is the `heimdallr` recipient in `secrets/secrets.nix`; if the
  private half is lost, make a new key, update `secrets.nix` and re-key
  `tailscale.age`.
- If Tailscale shows logged out after boot, the auth key in
  `secrets/tailscale.age` is expired or single-use: run
  `sudo tailscale up --ssh` and replace it, then delete the installer's stale
  node in the Tailscale admin console.
- After a reinstall the SSH host key changes, so `ssh-keygen -R` the old one.

## Deploying

thor's rebuild does not build heimdallr. Deploy with
`nixos-rebuild switch --flake .#heimdallr --target-host ed@heimdallr --sudo`
from thor, or let the nightly auto-upgrade take `main`. The Pi rebuilds its
own kernel whenever the nixos-hardware pin moves it.

## Backups

`backup.nix` copies n8n, Grafana and ntfy state to thor's restic REST server
nightly at 03:00 (see the thor README). Prometheus metrics, Loki logs and the
blocky query log are not backed up.

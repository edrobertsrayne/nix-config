# nix-config

NixOS configuration for thor and its microvm guests (mimir, njord), plus the
heimdallr (Raspberry Pi 5) host and its SD installer. See `CLAUDE.md` for conventions and
`docs/` for runbooks. To install or reinstall heimdallr, see `docs/heimdallr.md`.

Not declared here:

- libvirt VMs on thor (`hoas`, Home Assistant): runtime state, managed with
  `virsh`. Their images are on the snapshotted `zroot/libvirt` dataset.
- Dokploy and its apps on njord: see `docs/dokploy.md`.
- The odin and freyja laptops, which back up to thor: see `docs/backup.md`.
- PiKVM: console, BIOS and power control for thor when SSH is gone.

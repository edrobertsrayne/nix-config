# thor

The main server. Bare metal, x86, booting with systemd-boot. Root is reset on
every boot (`_rollback.nix`); `/persist` and `/srv` survive.

## Storage

| Path | What |
|---|---|
| `zroot` (ZFS, NVMe) | `/persist` (system state, SSH host keys), `/srv` (service data), libvirt images |
| `/mnt/storage` | mergerfs over `/mnt/disk*` (HDDs): media, restic repos |
| `/mnt/ssd` | ext4 SSD: Immich, downloads, swapfile |

ZFS cannot host swap safely, so the second swap tier is a file on `/mnt/ssd`
behind zram. The `tank` group has the same GID on thor and mimir
(`modules/settings/storage.nix`) so the shared media directories work.

## Services

`thor.nix` imports them all; the groups are:

- Media: Jellyfin, Navidrome, DLNA, Seerr, Immich, Paperless.
- Apps: Vaultwarden, Karakeep, Kutt, SearXNG, Bar Assistant, BentoPDF,
  OpenTodo, Homepage, Portainer.
- Infra: blocky and Postgres (Immich's), Samba and NFS, Tailscale,
  cloudflared, the restic REST server, cAdvisor, blackbox, speedtest,
  smartd, fan control.

## Hindsight

Hindsight's API listens only on `127.0.0.1:8888`; the Control Plane is
disabled. Its PostgreSQL data lives in the `hindsight_pg_data` Docker volume
under `/srv/docker`, which Restic excludes, so `hindsight-backup.service` runs
`hindsight-admin backup` into `/var/lib/hindsight/backups/hindsight.zip` before
the nightly `thor-state` snapshot. Restore with a fresh database volume and
`docker exec hindsight hindsight-admin restore /backups/hindsight.zip --yes`;
restore replaces the target schema.

Tailnet-only access is `https://hindsight.dusky-bellatrix.ts.net/` via
`svc:hindsight`; thor's `tailscale-services` unit runs
`tailscale serve --service=svc:hindsight --https=443 http://127.0.0.1:8888`.
The service must first be defined in the Tailscale admin console with endpoint
`tcp:443` and `tag:web` (or it is never approved); grant only intended
users/tags access to port 443. Do not add a Cloudflare tunnel ingress, Funnel,
or LAN firewall opening for Hindsight.

## Guests

mimir and njord are microvm.nix guests (`_microvm-host.nix`, `bridge.nix`),
built and deployed by thor's rebuild. Their `/nix/store` is shared read-only
from thor, so they have no nix-daemon.

- **mimir** has persistent images for `/persist` and `/srv`, and shares
  `/mnt/storage` and `/mnt/ssd/downloads` over virtiofs. Its tailscale uses a
  Mullvad exit node.
- **njord** runs Dokploy (Docker Swarm + Traefik). Dokploy is deliberately not
  declared in Nix: it installs and updates itself, so its version is state on
  the machine. Things the code does not show:
  - Install it with `ADVERTISE_ADDR=192.168.68.130`, or the script guesses a
    public IP.
  - The first visitor to the UI claims admin, so create the account at once.
  - Traefik serves plain HTTP; Cloudflare terminates TLS (SSL mode Full) and
    Let's Encrypt stays off in Dokploy.
  - The tunnel is locally managed: `modules/hosts/njord/cloudflared.nix` is
    the source of truth. Never create or convert it in the Cloudflare
    dashboard, which would push remote config over the local ingress. All app
    hostnames come from a wildcard `CNAME` to the tunnel; do not add per-app
    DNS records.
  - `dokploy-traefik` is a plain container, not a Swarm service, because
    Dokploy's Web Server actions look for that name.
    `njord/traefik-watchdog.nix` restarts or recreates it, using
    `install.sh`'s run arguments, which drops ports added in the UI. Stop
    `dokploy-traefik-watchdog.timer` to keep it down on purpose.

## Other

- `hoas` (Home Assistant) is a libvirt VM, not declared in Nix. Its images are
  on the snapshotted `zroot/libvirt` dataset.
- PiKVM is the way in when SSH is gone.

## Backups

All backups are local to thor. There is no off-site copy.

| Repo | Source | Disk |
|---|---|---|
| `thor-state` | `/srv` and `/persist` plus a `pg_dumpall` | HDD |
| `thor-state-ssd` | `restic copy` of `thor-state` | SSD |
| `thor-immich` | `/mnt/ssd/immich` | HDD |
| `odin`, `freyja` | laptops, over the tailnet | HDD |
| `heimdallr` | n8n, Grafana and ntfy state, nightly | HDD |

Every repo is on a different physical disk from its source, so thor-state
survives losing either the HDD or the SSD. Immich and the clients have one copy.

- Excluded from thor-state: `/srv/docker`, logs and metrics, the live Postgres
  files (the dump covers them) and Ollama models. thor-immich skips thumbnails
  and encoded video. The guests' disk images are not backed up, so the \*arr
  databases have only ZFS snapshots.
- The job takes one atomic ZFS snapshot of `/srv` and `/persist` and backs up
  from it, so SQLite databases are crash-consistent. The snapshot automounts are
  triggered with `nsenter -t 1 -m`: from a private mount namespace ZFS uses the
  stage-1 mountpoint (`/sysroot/persist`) and the directory looks empty
  (`Unable to automount` in `/proc/spl/kstat/zfs/dbgmsg`).
- Restore with the wrappers `restic-thor-state`, `restic-thor-state-ssd` and
  `restic-thor-immich`. Snapshot paths start with
  `/srv/.zfs/snapshot/restic/` or `/persist/.zfs/snapshot/restic/`. Prefer a
  ZFS snapshot for a recent mistake.
- One password (`secrets/restic-password.age`) unlocks every repo.
  **Keep a copy off thor**: agenix and Vaultwarden both live on thor, so if
  thor is lost the backups are unreadable without it.
- The REST server (`restic-server.nix`, `svc:restic`, tailnet-only) runs with
  `--private-repos` and `--append-only`, so a compromised laptop cannot erase
  its history; thor prunes those repos itself. Each client has its own login in
  `secrets/restic-rest-users.age`, and a name in `clients` in
  `restic-server.nix`. A laptop runs a daily systemd user timer for
  `restic backup` against `rest:https://restic.dusky-bellatrix.ts.net/<host>/`
  and must never run
  `forget` or `prune`.
- Periodically test a restore: `PRAGMA integrity_check` on a restored
  Vaultwarden database, `cmp` one Immich original, and confirm the newest
  `thor-state-ssd` snapshot's `original` ID matches thor-state's.
- Before adding a disk to mergerfs, check the create policy
  (`getfattr -n user.mergerfs.category.create /mnt/storage/.mergerfs`). If it
  spreads a repo's packs across disks (anything but `ep*`), one failed disk
  damages every repo on the pool.
- heimdallr's job copies live SQLite files, so a restore may need SQLite's own
  recovery. Metrics, logs and the blocky query log are not backed up.

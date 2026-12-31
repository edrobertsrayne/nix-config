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

## iPad share

The `ipad` SMB share (`/mnt/ssd/ipad`, user `ipad`) is writable from the home
LAN, so the iPad needs no Tailscale. Its Samba password is not in Nix: set it
once with `sudo smbpasswd -a ipad`. It persists in `/var/lib/samba`.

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

Every repo is on thor. All but `thor-state-ssd` and `heimdallr` are also copied
off-site.

| Repo | Source | Disk |
|---|---|---|
| `thor-state` | `/srv` and `/persist` plus a `pg_dumpall` | HDD |
| `thor-state-ssd` | `restic copy` of `thor-state` | SSD |
| `thor-immich` | `/mnt/ssd/immich` | HDD |
| `thor-ipad` | `/mnt/ssd/ipad` | HDD |
| `odin`, `freyja` | laptops, over the tailnet | HDD |
| `heimdallr` | n8n, Grafana and ntfy state, nightly | HDD |

Every repo is on a different physical disk from its source, so thor-state
survives losing any one HDD or the SSD. Immich, the iPad share and the clients
have one local copy.

- Excluded from thor-state: `/srv/docker`, logs and metrics, the live Postgres
  files (the dump covers them). thor-immich skips thumbnails
  and encoded video. The guests' disk images are not backed up, so the \*arr
  databases have only ZFS snapshots.
- The job takes one atomic ZFS snapshot of `/srv` and `/persist` and backs up
  from it, so SQLite databases are crash-consistent. The snapshot automounts are
  triggered with `nsenter -t 1 -m`: from a private mount namespace ZFS uses the
  stage-1 mountpoint (`/sysroot/persist`) and the directory looks empty
  (`Unable to automount` in `/proc/spl/kstat/zfs/dbgmsg`).
- Restore with the wrappers `restic-thor-state`, `restic-thor-state-ssd` and
  `restic-thor-immich` and `restic-thor-ipad`. thor-state snapshot paths start
  with `/srv/.zfs/snapshot/restic/` or `/persist/.zfs/snapshot/restic/`. Prefer
  a ZFS snapshot for a recent mistake.
- One password (`secrets/restic-password.age`) unlocks every repo, local and
  off-site. **Keep a copy off thor**: agenix and Vaultwarden both live on thor,
  so if thor is lost the backups are unreadable without it.
- `restic-offsite.nix` copies `thor-state`, `thor-immich`, `thor-ipad`, `odin`
  and `freyja` nightly to Hetzner Storage Box `u768828`, under `restic/<name>`. Restore with
  `sudo restic-offsite-<name> restore latest --target <dir>`. Without thor, the
  repo is `sftp://u768828@u768828.your-storagebox.de:23/restic/<name>`. The keys
  that decrypt the box's SSH key live on thor, so keep the Hetzner account login
  off thor too, to grant access to a new one.
- **Weekly Storage Box snapshots are enabled in Hetzner Console.** thor can
  delete the off-site repos, so the snapshots are what survives a compromised
  thor.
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
- The mergerfs pool keeps the default `pfrd` create policy by choice, so backup
  repos can grow across both disks. Losing either disk can therefore damage any
  repo on the pool. There is no parity, and nothing in the backups is considered
  critical.
- heimdallr's job copies live SQLite files, so a restore may need SQLite's own
  recovery. Metrics, logs and the blocky query log are not backed up.

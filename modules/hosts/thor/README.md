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

Hindsight `1.4.0` and `pgvector/pgvector:pg18` are digest-pinned in
`modules/hindsight.nix`, on an isolated `hindsight` Docker network. Only the
API is published, on loopback `127.0.0.1:8888`; the Control Plane is disabled
(`HINDSIGHT_ENABLE_CP=false`) and the database container publishes no host
port. Change the tag and digest deliberately, after a backup.

### OpenCode Go

The API runs with `HINDSIGHT_API_LLM_PROVIDER=opencode-go`,
`HINDSIGHT_API_LLM_MODEL=deepseek-v4.1-flash` and
`HINDSIGHT_API_LLM_BASE_URL=https://opencode.ai/inference/go/openai/v1`.
Hindsight's built-in default (`deepseek-v4-flash` on the legacy `/zen/go/v1`
endpoint) is absent from the current OpenCode catalog; recheck
`https://opencode.ai/inference/go/v1/models` before changing the pin.

Secrets are agenix files in `secrets/`, root-owned mode `0400`, declared in
`modules/hindsight.nix`. Only ciphertext is committed.
`secrets/hindsight.age` is a dotenv file read by Hindsight:

```dotenv
HINDSIGHT_API_LLM_API_KEY=<opencode-go-api-key>
HINDSIGHT_API_DATABASE_URL=postgresql://hindsight_user:<db-password>@hindsight-db:5432/hindsight_db
HINDSIGHT_API_TENANT_API_KEY=<hindsight-tenant-api-key>
HINDSIGHT_API_MCP_AUTH_TOKEN=<hindsight-mcp-token>
```

`secrets/hindsight-db.age` holds the matching
`POSTGRES_PASSWORD=<db-password>`. Generate the database password and Hindsight
tokens with `openssl rand -hex 32`; the OpenCode Go key is only the LLM
credential, not the Hindsight client key. Hindsight reads
`HINDSIGHT_API_LLM_API_KEY`, not `OPENCODE_GO_API_KEY`. Edit with
`agenix -e secrets/hindsight.age` and `agenix -e secrets/hindsight-db.age`;
never put plaintext in the repo or Nix `environment`.

### Storage and backups

Its PostgreSQL data lives in the `hindsight_pg_data` Docker volume under
`/srv/docker`, which survives thor's root wipe but is excluded from Restic.
`/var/lib/hindsight/backups` is persisted under `/persist`;
`hindsight-backup.service` runs `hindsight-admin backup` into
`/var/lib/hindsight/backups/hindsight.zip` before the nightly `thor-state`
snapshot, so Restic keeps historical copies. Back up manually with
`docker exec hindsight hindsight-admin backup /backups/manual.zip`. Restore
only into a fresh database volume: stop `docker-hindsight.service`, remove
`hindsight_pg_data` (or use a new volume), start `docker-hindsight-db.service`,
then `docker exec hindsight hindsight-admin restore /backups/hindsight.zip --yes`.
Restore replaces the target schema; preserve the old volume until recall is
verified.

### Health checks

```sh
systemctl is-active docker-hindsight-db.service docker-hindsight.service
docker exec hindsight-db pg_isready -U hindsight_user -d hindsight_db
curl -fsS http://127.0.0.1:8888/health/live
curl -fsS http://127.0.0.1:8888/health/ready
```

`/health/live` is liveness; `/health/ready` checks the database and is what
`docker-hindsight.service` waits for on start (up to 300 seconds). An
unauthenticated `GET /v1/default/banks` must return `401`.

### Tailnet access

Tailnet-only access is `https://hindsight.dusky-bellatrix.ts.net/` via
`svc:hindsight`; thor's `tailscale-services` unit runs
`tailscale serve --service=svc:hindsight --https=443 http://127.0.0.1:8888`.
The service must first be defined in the Tailscale admin console with endpoint
`tcp:443` and `tag:web` (or it is never approved), with thor (`tag:server`)
approved as a service host and access granted only to intended users/tags on
port 443; do not weaken ACLs. Verify with:

```sh
tailscale serve status --json | jq '.Services."svc:hindsight"'
tailscale status --json | jq '.Self.CapMap."service-host"'
```

Do not add a Cloudflare tunnel ingress, Funnel, or LAN firewall opening for
Hindsight.

### Deploy, rollback, and manual steps

Deploy with `nix fmt`, `nix flake check`, then
`sudo nixos-rebuild test --flake .#thor`; verify the health checks and tailnet
URL before `sudo nixos-rebuild switch --flake .#thor`. Merging to `main` also
deploys through thor's nightly upgrade. A failed `test` generation rolls back
with `sudo nixos-rebuild switch --rollback`; leave both volumes in place. To
withdraw the Tailscale endpoint first, run
`tailscale serve drain svc:hindsight`, then
`tailscale serve clear svc:hindsight`. Never point an older Hindsight image at
a schema migrated by a newer release: restore the pre-upgrade backup into a
fresh database volume and verify recall before switching back.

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

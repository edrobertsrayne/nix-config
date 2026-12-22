# nix-config

NixOS configuration for a small home fleet, built with flake-parts and the
dendritic pattern: every `.nix` file under `modules/` is one aspect, loaded
automatically by `import-tree`. `CLAUDE.md` holds the working rules and deploy
commands; most maintenance is done by agents.

## Machines

| Host | Role | Runs on | Deployed by |
|---|---|---|---|
| [thor](modules/hosts/thor/README.md) | Main server: media, files, apps, backups | Bare metal, ZFS + mergerfs | `nixos-rebuild` on thor; nightly auto-upgrade from `main` |
| mimir | Download stack (\*arr, SABnzbd, Transmission, slskd), behind a Mullvad exit node | microvm guest on thor | thor's rebuild |
| njord | Dokploy and its apps, published by a Cloudflare tunnel | microvm guest on thor | thor's rebuild |
| [heimdallr](modules/hosts/heimdallr/README.md) | Monitoring, ntfy, n8n, second DNS | Raspberry Pi 5, NVMe + SD | Own `nixos-rebuild` from thor; nightly auto-upgrade |

Not declared here:

- `hoas` (Home Assistant): a libvirt VM on thor, managed with `virsh`.
- The odin and freyja laptops (Omarchy): they back up to thor.
- PiKVM: console, BIOS and power control for thor when SSH is gone.

## Layout

- `modules/*.nix`: one aspect each (a service, a utility, a system concern).
  A host chooses aspects in its own `modules/hosts/<host>/<host>.nix`.
- `modules/settings/`: shared values (hosts and addresses, ports, network,
  storage, user, domains).
- `modules/lib/`: helpers other modules call. `mkNixosSystem` builds a host;
  `mkService` (`service.nix`) publishes a service from its own host (tunnel
  name, optional Tailscale Service, homepage tile, blackbox probe);
  `monitoring.nix` lists every host's config for the aspects that collect
  from all of them.
- `modules/utilities/`, `modules/neovim/` (nvf), `modules/home-manager.nix`:
  the user environment.
- Files prefixed `_` are tracked but not auto-loaded; the host module imports
  them.

## Networking

- Everything is reachable over Tailscale; `tailscale0` is the trusted
  interface. Backup and metrics traffic is tailnet-only.
- Public names: thor, mimir and heimdallr each run a Cloudflare tunnel
  (`modules/cloudflared.nix`, UUID in `modules/hosts/<host>/cloudflared.nix`)
  that serves the services on that host from loopback, with one CNAME per
  name synced from the config. There is no wildcard CNAME. Cloudflare Access
  gates them through a wildcard allow app managed in the dashboard (it lists
  personal emails) plus bypass apps synced from the config. njord's tunnel
  serves `robertsrayne.uk`.
- On the tailnet, services that others talk to, or that need to skip
  Cloudflare (uploads, timeouts), are Tailscale Services at
  `https://<name>.dusky-bellatrix.ts.net`, served from whichever host
  declares them. There is no split-horizon DNS, so other names go through
  Cloudflare even from the tailnet.
- nginx is only a loopback helper on thor for Bar Assistant and BentoPDF.
- blocky provides DNS on thor and heimdallr (so DNS survives either being
  down). Both write their query log to `svc:postgres` on heimdallr. Moving
  DNS to a Tailscale Service is #276.

## Deployment

Merging to `main` is deploying: thor and heimdallr each pull `main` nightly
and boot into it. CI runs `nix flake check` and `nix fmt`. Commands and the
order for manual deploys are in `CLAUDE.md`.

## State and secrets

- thor and heimdallr reset their root on every boot (ZFS and Btrfs snapshot
  rollback); the guests use tmpfs root. State is declared where it is owned or
  in `modules/persistence.nix`.
- Secrets are agenix files in `secrets/`, keyed to each host's SSH host key
  (`secrets/secrets.nix`). See the `secrets` skill.

## Monitoring

Each module declares its own `monitoring.*` scrape jobs and Grafana
dashboards; Prometheus and Grafana on heimdallr collect them from every host.
Alerts go Prometheus and the Loki ruler → Alertmanager → `alertmanager-ntfy` →
ntfy (`modules/alert-rules.nix`); see the [heimdallr alerting
guide](modules/hosts/heimdallr/README.md#alerting).
Dashboards are read-only in Grafana; changes go through the repo.

Community dashboards in `modules/dashboards/` are patched once and committed;
nothing is fetched at build time. When refreshing one, download the revision
from grafana.com and:

- delete `__inputs` and `__requires`, and replace the `${DS_PROMETHEUS}` and
  `${DS_LOKI}` placeholders with the provisioned datasource names, because file
  provisioning never fills them and every panel would error;
- set `.id = null`, because Grafana rejects a provisioned id that collides;
- set `.uid` to a stable slug so re-provisioning updates in place.

## Backups

thor backs up its own state and the Immich library with restic to other disks
on thor, and runs the REST server that odin, freyja and heimdallr back up to.
There is no off-site copy. Details are in the
[thor README](modules/hosts/thor/README.md#backups).

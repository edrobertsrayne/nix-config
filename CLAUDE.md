# Working in this repo

The code is the documentation. Do not add README or docs for anything the code
already shows; put a short comment next to the code only for a non-obvious
constraint (why, never what or when). Do not comment anything a reader can
work out from the code itself, including file headers, build commands and
option explanations. The root `README.md` and the per-host READMEs under
`modules/hosts/` give the overview and the facts code cannot express (state
outside the repo, recovery traps); keep them high level.

- Before SSHing (or `tailscale ssh`-ing) into thor, mimir, or njord to check
  status/logs, run `hostname` first — the session may already be running
  directly on the target machine (e.g. on thor itself), in which case just
  run the commands locally instead of over SSH.
- Never build aarch64 packages on x86 hardware; use the `--build-host` flag
  to build them on the target aarch64 host.
- `import-tree` loads every git-tracked `.nix` file under `modules/`. A new
  file does nothing until it is `git add`-ed. Files prefixed `_` are tracked
  but not auto-loaded; something must import them explicitly (`thor.nix`
  imports its own).
- Deploy: `nix flake check`, then `sudo nixos-rebuild test --flake .#thor`
  (reverts on reboot), then `switch`. mimir and njord are microvm guests built
  and deployed by thor's rebuild; never rebuild them on the guest itself or
  with `--target-host` (read-only store, no nix-daemon).
- Merging to `main` is deploying: thor's nightly auto-upgrade builds `main`
  from GitHub and boots into it at the next reboot, replacing any local
  generation that is not on `main`.
- A service publishes itself from the host that runs it: `mkService`
  (`modules/lib/service.nix`) in its own aspect adds its public name to that
  host's Cloudflare tunnel (`tunnel.ingress`), an optional Tailscale Service
  (`tailnet.services`), a homepage tile and a blackbox probe. Each host's
  `cloudflared-dns` unit syncs the CNAMEs. Services on other hosts reach it by
  its Service URL (`lib.svcUrl`), never by host; consumers on the same host
  use loopback. A new Service must first be
  defined in the Tailscale admin console with `tag:web`, or it never gets
  approved. `bypass = true` adds a bypass Access app, synced by the host's
  `cloudflared-access` unit; the wildcard allow app stays in the dashboard
  because it lists personal emails.
- heimdallr runs the monitoring stack (Prometheus, Alertmanager, Loki,
  Grafana), ntfy and n8n. Each host declares its own scrape jobs and
  dashboards under `monitoring.*`; Prometheus and Grafana on heimdallr collect
  them from every host. heimdallr is not built by thor's rebuild: deploy it
  with `nixos-rebuild switch --flake .#heimdallr --target-host ed@heimdallr
  --sudo` from thor, or let its nightly auto-upgrade take `main`.
- `nix flake check` treats alert rules as plain strings. Check PromQL with
  `nix eval --raw .#nixosConfigurations.heimdallr.config.services.prometheus.rules
  --apply 'r: builtins.elemAt r 0' > rules.yml` and
  `nix shell nixpkgs#prometheus.cli -c promtool check rules rules.yml`.
- thor's root is wiped every boot. State that must survive is declared in the
  owning module or `modules/persistence.nix`.
- Secrets: see the `secrets` skill.

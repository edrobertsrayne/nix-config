# Dokploy on njord

Dokploy is deliberately not declared in Nix beyond the guest. It installs and
updates itself, so its version is state on the machine, not a value in this
repo. Its apps are reached through the tunnel declared in
`modules/cloudflared.nix` (`cloudflared-njord`); the credentials live in
`secrets/cloudflare-njord.age`.

## Bootstrap (one-time, after the first successful rebuild)

```sh
ssh 192.168.68.130

sudo tailscale up   # interactive auth on first boot

# ADVERTISE_ADDR is required: otherwise the script guesses a public IP.
curl -sSL https://dokploy.com/install.sh \
  | sudo ADVERTISE_ADDR=192.168.68.130 sh
```

Then, from `http://192.168.68.130:3000`:

1. Create the admin account immediately — the first visitor to the UI claims
   it.
2. Give each app a domain under `robertsrayne.uk`. Traefik serves plain HTTP on
   port 80; Cloudflare terminates TLS.
3. In Dokploy's settings, disable Let's Encrypt.

In Cloudflare, set SSL/TLS mode to **Full** (or **Full (Strict)**). The
wildcard `CNAME` for `*.robertsrayne.uk` points at the tunnel; traefik's routers
decide which app answers.

## Cloudflare tunnel

`cloudflared-njord` runs on the guest and forwards every `*.robertsrayne.uk`
host to traefik on `127.0.0.1:80`. It is **locally-managed**: the ingress in
`modules/cloudflared.nix` is the source of truth. A tunnel created in the
Cloudflare dashboard is remotely-managed and pushes its dashboard config over
the local ingress, so do not convert or recreate this one there.

To replace the tunnel:

1. `nix run nixpkgs#cloudflared -- tunnel create njord`
2. Encrypt the new credentials file:
   ```sh
   cd secrets
   cat ~/.cloudflared/<uuid>.json | nix run github:ryantm/agenix -- -e cloudflare-njord.age
   ```
3. Put the new UUID in `modules/cloudflared.nix`.
4. Point the wildcard `CNAME` for `*.robertsrayne.uk` at
   `<uuid>.cfargotunnel.com`, proxied. All app hostnames are served through
   that wildcard; do not add per-app DNS records.
5. Deploy thor, verify, then delete the old tunnel.

`cloudflared tunnel create` needs `~/.cloudflared/cert.pem`. `cloudflared
tunnel login` works over SSH: open the printed URL in any browser and the CLI
downloads the certificate.

## Recovering dokploy-traefik

`dokploy-traefik` is a plain container, not a Swarm service, because Dokploy's
Web Server actions act on a container with that name.
`modules/hosts/njord/traefik-watchdog.nix` restarts or recreates it. A recreate
uses `install.sh`'s run arguments, so it drops any extra ports added in
Dokploy's UI. To keep it down on purpose, first run
`systemctl stop dokploy-traefik-watchdog.timer`.

If the watchdog can't bring it back, check
`journalctl -u dokploy-traefik-watchdog` on njord. Dokploy's Settings > Web
Server > Reload Traefik fails on a missing container. Recreate it with the
arguments from Dokploy's `install.sh` (check the image tag there). Its config in
`/etc/dokploy/traefik` survives:

```sh
ssh 192.168.68.130 'sudo docker run -d \
  --name dokploy-traefik --restart always \
  --network dokploy-network \
  -v /etc/dokploy/traefik/traefik.yml:/etc/traefik/traefik.yml \
  -v /etc/dokploy/traefik/dynamic:/etc/dokploy/traefik/dynamic \
  -v /var/run/docker.sock:/var/run/docker.sock:ro \
  -p 80:80/tcp -p 443:443/tcp -p 443:443/udp \
  traefik:v3.6.25'
```

{inputs, ...}: let
  inherit (inputs.self.settings.server) domain;
in {
  # A host's own tunnel, serving whatever its services put in tunnel.ingress.
  # The host sets tunnel.id and the `cloudflared` credentials secret. Tunnels
  # must stay locally-managed (`cloudflared tunnel create`, not the dashboard):
  # a remotely-managed tunnel pushes its dashboard ingress over this config.
  flake.modules.nixos.cloudflared = {
    config,
    lib,
    pkgs,
    ...
  }: let
    inherit (config.tunnel) id ingress;

    # Locally-managed tunnels never create their own DNS records, and
    # `cloudflared tunnel route dns` writes into whichever zone its cert.pem
    # was issued for. The ingress is the source of truth instead: each name
    # gets a proxied CNAME to the tunnel, and any CNAME still pointing at the
    # tunnel that the ingress no longer lists is deleted.
    syncDns = pkgs.writeShellApplication {
      name = "cloudflared-dns";
      runtimeInputs = with pkgs; [curl gnugrep jq];
      text = ''
        target=${id}.cfargotunnel.com
        wanted=(${lib.escapeShellArgs (lib.attrNames ingress)})

        cf() {
          curl -fsS -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
            -H "Content-Type: application/json" "$@"
        }
        api=https://api.cloudflare.com/client/v4

        zone=$(cf "$api/zones?name=${domain}" | jq -er '.result[0].id')
        records=$(cf "$api/zones/$zone/dns_records?type=CNAME&per_page=1000")
        if [ "$(jq '.result_info.total_count > .result_info.count' <<<"$records")" = true ]; then
          echo "more CNAMEs than one page; refusing to prune from a partial list" >&2
          exit 1
        fi

        for name in "''${wanted[@]}"; do
          body=$(jq -nc --arg n "$name" --arg c "$target" \
            '{type: "CNAME", name: $n, content: $c, proxied: true}')
          existing=$(jq -c --arg n "$name" '.result[] | select(.name == $n)' <<<"$records")
          if [ -z "$existing" ]; then
            cf -X POST "$api/zones/$zone/dns_records" --data "$body" >/dev/null
            echo "created $name"
          elif [ "$(jq -r '"\(.content) \(.proxied)"' <<<"$existing")" != "$target true" ]; then
            cf -X PATCH "$api/zones/$zone/dns_records/$(jq -r .id <<<"$existing")" --data "$body" >/dev/null
            echo "updated $name"
          fi
        done

        jq -r --arg c "$target" '.result[] | select(.content == $c) | "\(.id) \(.name)"' <<<"$records" |
          while read -r rid name; do
            if ! printf '%s\n' "''${wanted[@]}" | grep -qxF "$name"; then
              cf -X DELETE "$api/zones/$zone/dns_records/$rid" >/dev/null
              echo "deleted $name"
            fi
          done
      '';
    };
  in {
    config = lib.mkIf (id != null) {
      # `CLOUDFLARE_API_TOKEN=<token>`, scoped to the domain's zone (DNS edit).
      age.secrets.cloudflare-tunnel-sync.file = ../secrets/cloudflare-tunnel-sync.age;

      services.cloudflared = {
        enable = true;
        tunnels.${id} = {
          credentialsFile = config.age.secrets.cloudflared.path;
          default = "http_status:404";
          inherit ingress;
        };
      };

      systemd.services.cloudflared-dns = {
        wantedBy = ["multi-user.target"];
        wants = ["network-online.target"];
        after = ["network-online.target"];
        startLimitIntervalSec = 0;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe syncDns;
          EnvironmentFile = config.age.secrets.cloudflare-tunnel-sync.path;
          DynamicUser = true;
          Restart = "on-failure";
          RestartSec = "1min";
        };
      };
    };
  };
}

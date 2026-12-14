{inputs, ...}: let
  inherit (inputs.self.settings) ports;
  inherit (inputs.self.settings.server) domain njordDomain;
  tunnel = "23c4423f-ec30-423b-ba18-ba18904ddb85";
in {
  flake.modules.nixos = {
    # thor's only public way in: an outbound tunnel to Cloudflare that forwards
    # every name under the domain to nginx on loopback, behind Cloudflare Access.
    cloudflared = {config, ...}: {
      age.secrets.cloudflared.file = ../secrets/cloudflare-thor.age;

      services.cloudflared = {
        enable = true;
        tunnels."${tunnel}" = {
          credentialsFile = config.age.secrets.cloudflared.path;
          default = "http_status:404";
          ingress = {
            "*.${domain}" = "http://127.0.0.1:80";
          };
        };
      };
    };

    # Grafana, ntfy and n8n straight from heimdallr, so alerting stays reachable
    # when thor is down. Explicit CNAMEs for these names override the wildcard
    # that points at thor's tunnel; same locally-managed rule as below.
    cloudflared-heimdallr = {
      config,
      lib,
      pkgs,
      ...
    }: let
      heimdallrTunnel = "6785e781-84e1-45e9-8050-af94e80b6a99";
      ingress = {
        "grafana.${domain}" = "http://127.0.0.1:${toString ports.grafana}";
        "ntfy.${domain}" = "http://127.0.0.1:${toString ports.ntfy}";
        "n8n.${domain}" = "http://127.0.0.1:${toString ports.n8n}";
      };

      # Locally-managed tunnels never create their own DNS records, and
      # `cloudflared tunnel route dns` writes into whichever zone its cert.pem
      # was issued for. The ingress is the source of truth instead: each name
      # gets a proxied CNAME to the tunnel, and any CNAME still pointing at the
      # tunnel that the ingress no longer lists is deleted.
      syncDns = pkgs.writeShellApplication {
        name = "cloudflared-heimdallr-dns";
        runtimeInputs = with pkgs; [curl gnugrep jq];
        text = ''
          target=${heimdallrTunnel}.cfargotunnel.com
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
            while read -r id name; do
              if ! printf '%s\n' "''${wanted[@]}" | grep -qxF "$name"; then
                cf -X DELETE "$api/zones/$zone/dns_records/$id" >/dev/null
                echo "deleted $name"
              fi
            done
        '';
      };
    in {
      age.secrets = {
        cloudflared.file = ../secrets/cloudflare-heimdallr.age;
        # `CLOUDFLARE_API_TOKEN=<token>`, scoped to Zone.DNS:Edit on the domain.
        cloudflare-heimdallr-dns.file = ../secrets/cloudflare-heimdallr-dns.age;
      };

      services.cloudflared = {
        enable = true;
        tunnels."${heimdallrTunnel}" = {
          credentialsFile = config.age.secrets.cloudflared.path;
          default = "http_status:404";
          inherit ingress;
        };
      };

      systemd.services.cloudflared-heimdallr-dns = {
        wantedBy = ["multi-user.target"];
        wants = ["network-online.target"];
        after = ["network-online.target"];
        startLimitIntervalSec = 0;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = lib.getExe syncDns;
          EnvironmentFile = config.age.secrets.cloudflare-heimdallr-dns.path;
          DynamicUser = true;
          Restart = "on-failure";
          RestartSec = "1min";
        };
      };
    };

    # Dokploy's apps on njord, under their own zone. The tunnel must stay
    # locally-managed (`cloudflared tunnel create`, not the dashboard): a
    # remotely-managed tunnel pushes its dashboard ingress over this config.
    cloudflared-njord = {config, ...}: {
      age.secrets.cloudflared.file = ../secrets/cloudflare-njord.age;

      services.cloudflared = {
        enable = true;
        tunnels."6150ace9-a2a6-4444-b1ad-8b20d96e0f5b" = {
          credentialsFile = config.age.secrets.cloudflared.path;
          default = "http_status:404";
          ingress = {
            "*.${njordDomain}" = "http://127.0.0.1:80";
          };
        };
      };
    };
  };
}

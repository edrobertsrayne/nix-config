#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
repo_root=$(git -C "$script_dir" rev-parse --show-toplevel)
wifi_conf=${WIFI_CONF:-$script_dir/wifi.conf}
base_link=${BASE_LINK:-$repo_root/result-rpi5}
out_dir=${OUT_DIR:-$repo_root/result-rpi5-image}
out=$out_dir/rpi5-sd-image.img.zst

umask 077

die() {
  echo "error: $*" >&2
  exit 1
}

if [[ ${1:-} == "--help" || ${1:-} == "-h" ]]; then
  cat <<EOF
Build and provision the rpi5 SD image.

Wi-Fi config:  ${wifi_conf}
Base image:    ${base_link}
Final image:   ${out}

The Wi-Fi file must be uncommitted, mode 0600, and contain a 64-hex PSK.
EOF
  exit 0
fi

[[ -f $wifi_conf ]] || die "Wi-Fi config not found: $wifi_conf"
[[ $(stat -c '%a' "$wifi_conf") == "600" ]] || die "run: chmod 600 $wifi_conf"

wifi_rel=$(realpath --relative-to="$repo_root" "$wifi_conf")
[[ $wifi_rel != ../* ]] || die "Wi-Fi config must be inside $repo_root: $wifi_conf"

if git -C "$repo_root" ls-files --error-unmatch -- "$wifi_rel" >/dev/null 2>&1; then
  die "refusing to use a tracked Wi-Fi config: $wifi_rel"
fi
git -C "$repo_root" check-ignore -q -- "$wifi_rel" ||
  die "add $wifi_rel to .gitignore so it cannot be committed"

active=$(grep -vE '^[[:space:]]*(#|$)' "$wifi_conf" || true)
grep -Eiq 'YOUR_SSID|REPLACE_WITH' <<<"$active" && die "Wi-Fi placeholders remain in $wifi_conf"
grep -Eq '^[[:space:]]*#psk=' "$wifi_conf" && die "remove the plaintext #psk= line from $wifi_conf"
grep -Eq '^[[:space:]]*country=[A-Z]{2}[[:space:]]*$' <<<"$active" || die "missing two-letter country in $wifi_conf"
grep -Eq '^[[:space:]]*ssid="[^"]+"' <<<"$active" || die "missing ssid=\"...\" in $wifi_conf"
grep -Eiq '^[[:space:]]*psk=[0-9a-f]{64}[[:space:]]*$' <<<"$active" || die "psk must be the 64-hex output from wpa_passphrase"

for cmd in mcopy mtype partx zstd sha256sum; do
  command -v "$cmd" >/dev/null || die "missing command: $cmd"
done

work=$(mktemp -d "${TMPDIR:-/tmp}/rpi5-image.XXXXXX")
trap 'rm -rf "$work"' EXIT

echo "Building base image..."
nix build \
  --out-link "$base_link" \
  "$repo_root#nixosConfigurations.rpi5.config.system.build.sdImage" \
  --print-build-logs

src=$(find -L "$base_link/sd-image" -maxdepth 1 -type f -name '*.img.zst' -print -quit)
[[ -n $src ]] || die "base image not found under $base_link/sd-image"

echo "Decrypting provisioning secrets..."
(
  cd "$repo_root/secrets"
  nix run github:ryantm/agenix -- -d user-password.age
) > "$work/user-password.hash"
(
  cd "$repo_root/secrets"
  nix run github:ryantm/agenix -- -d tailscale.age
) > "$work/tailscale.key"
[[ -s $work/user-password.hash ]] || die "decrypted password hash is empty"
[[ -s $work/tailscale.key ]] || die "decrypted Tailscale key is empty"

echo "Extracting base image..."
zstd -dc "$src" > "$work/rpi5.img"

start=$(partx -o START --nr 1 -g "$work/rpi5.img")
[[ -n $start ]] || die "could not find the firmware partition"
image="$work/rpi5.img@@$((start * 512))"

echo "Injecting credentials..."
mcopy -o -i "$image" "$wifi_conf" ::/wifi.conf
mcopy -o -i "$image" "$work/user-password.hash" ::/user-password.hash
mcopy -o -i "$image" "$work/tailscale.key" ::/tailscale.key

for name in wifi.conf user-password.hash tailscale.key; do
  mtype -i "$image" "::$name" >/dev/null
  mcopy -o -i "$image" "::$name" "$work/check-$name"
done
cmp "$work/check-wifi.conf" "$wifi_conf"
cmp "$work/check-user-password.hash" "$work/user-password.hash"
cmp "$work/check-tailscale.key" "$work/tailscale.key"

mtype -i "$image" ::/config.txt > "$work/config.txt"
grep -q '^kernel=u-boot.bin$' "$work/config.txt" || die "unexpected config.txt"
mtype -i "$image" ::/bcm2712-rpi-5-b.dtb >/dev/null
mtype -i "$image" ::/u-boot.bin >/dev/null

mkdir -p "$out_dir"
rm -f "$out" "$out.sha256"
echo "Compressing image..."
zstd -T0 -10 --rm "$work/rpi5.img" -o "$out"
chmod 600 "$out"
sha256sum "$out" > "$out.sha256"
chmod 600 "$out.sha256"

printf '\nimage:  %s\nsha256: %s\nsize:   %s\n' \
  "$out" \
  "$(cut -d' ' -f1 "$out.sha256")" \
  "$(du -h "$out" | cut -f1)"
echo "The image contains credentials; keep it private."

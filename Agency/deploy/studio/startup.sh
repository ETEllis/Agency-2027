#!/bin/bash
# Dedicated Linux host bootstrap. Runs once and installs no Agency credentials.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077
test "$(id -u)" = 0 || { echo "Use root on the approved host." >&2; exit 1; }
test -d /run/systemd/system && command -v apt-get >/dev/null || {
  echo "A systemd host with Debian or Ubuntu apt repositories is required." >&2
  exit 1
}
case "$(dpkg --print-architecture)" in amd64|arm64) ;; *) echo 'Use amd64 or arm64.' >&2; exit 1;; esac
install_root=/opt/agency-studio
config=/etc/agency-studio
# Prevent a provider's recurring startup action from silently reinstalling a
# manually removed service. Remove this marker only for a deliberate reinstall.
if [ -f "$config/removed" ]; then
  echo "Agency was removed by the operator. Bootstrap skipped."
  exit 0
fi
if [ -f "$install_root/provisioned" ] && [ -x "$install_root/caddy" ]; then
  echo "Agency dependencies already provisioned."
  exit 0
fi
for slug in "$config" "$install_root" /var/lib/agency-studio /var/lib/agency-edge; do
  test ! -L "$slug" || { echo "Unsafe path $slug." >&2; exit 1; }
done
if [ ! -f "$config/managed" ]; then
  for account in agency-studio agency-edge; do
    if id "$account" >/dev/null 2>&1 || getent group "$account" >/dev/null || [ -e "/var/lib/$account" ] || [ -e "/etc/systemd/system/$account.service" ]; then
      echo "Existing $account resources found. Inspect them before installation." >&2
      exit 1
    fi
  done
  if [ -e "$config" ] || [ -e "$install_root" ]; then
    echo "Existing installation path has no Agency marker. Refusing to overwrite." >&2
    exit 1
  fi
  install -d -o root -g root -m 0755 "$config"
  printf '%s\n' 'agency-studio-v1' > "$config/managed"
fi
test "$(cat "$config/managed")" = agency-studio-v1
install -d -o root -g root -m 0755 "$install_root"
for account in agency-studio agency-edge; do
  if ! id "$account" >/dev/null 2>&1; then
    useradd --system --user-group --no-create-home --home-dir "/var/lib/$account" --shell /usr/sbin/nologin "$account"
  fi
  test "$(id -u "$account")" != 0
  install -d -o "$account" -g "$account" -m 0700 "/var/lib/$account"
done
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get -y --no-install-recommends install ca-certificates curl
# Extract the signed distribution package without activating the system-wide
# Caddy service or replacing another site's Caddyfile.
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
chown _apt "$scratch"
(
  cd "$scratch"
  apt-get download caddy
)
chown root:root "$scratch"
chmod 0700 "$scratch"
dpkg-deb --extract "$scratch"/caddy_*.deb "$scratch/root"
install -o root -g root -m 0755 "$scratch/root/usr/bin/caddy" "$install_root/caddy"
"$install_root/caddy" version
touch "$install_root/provisioned"
echo "Bootstrap complete. Review the bundle and run apply.sh over verified SSH."

#!/bin/bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077
cd -- "$(dirname -- "$0")"
if [ "${1:-}" != --confirm ]; then
  echo 'This would install the @ARCH@ Agency office for @DOMAIN@ on a dedicated Linux host.'
  echo 'Review the bundle and host ownership, then run sudo bash apply.sh --confirm on that machine.'
  exit 0
fi
test "$(id -u)" = 0 || { echo 'Root on the approved host is required.' >&2; exit 1; }
test "$(dpkg --print-architecture)" = '@ARCH@' || { echo 'CPU architecture mismatch.' >&2; exit 1; }
test -f /etc/agency-studio/managed && test "$(cat /etc/agency-studio/managed)" = agency-studio-v1 &&
  test -x /opt/agency-studio/caddy && test ! -f /etc/agency-studio/removed || {
    echo 'Review and run startup.sh on the approved host first.' >&2
    exit 1
  }
for f in agency Caddyfile agency-studio.service agency-edge.service remove.sh SHA256SUMS; do
  test -f "$f" && test ! -L "$f" || { echo "Missing or unsafe file $f" >&2; exit 1; }
done
sha256sum --check --strict SHA256SUMS
printf '%s  agency\n' '@SHA256@' | sha256sum --check --strict
for unit in agency-studio agency-edge; do
  if [ -e "/etc/systemd/system/$unit.service" ] && ! grep -q '^ExecStart=/opt/agency-studio/' "/etc/systemd/system/$unit.service"; then
    echo "A different service owns $unit. No changes made." >&2
    exit 1
  fi
done

# Stage and validate before replacing anything a running service uses.
stage="$(mktemp -d /opt/agency-studio/setup.XXXXXX)"
trap 'rm -rf -- "$stage"' EXIT
install -m 0755 agency "$stage/agency"
install -m 0644 Caddyfile "$stage/Caddyfile"
printf '%s  %s\n' '@SHA256@' "$stage/agency" | sha256sum --check --strict
/opt/agency-studio/caddy validate --config "$stage/Caddyfile" --adapter caddyfile
install -o root -g root -m 0644 "$stage/Caddyfile" /etc/agency-studio/Caddyfile
install -o root -g root -m 0755 remove.sh /opt/agency-studio/remove.sh
for unit in agency-studio agency-edge; do
  install -o root -g root -m 0644 "$unit.service" "/etc/systemd/system/$unit.service"
done
mv -f -- "$stage/agency" /opt/agency-studio/agency
systemctl daemon-reload
systemctl enable agency-studio.service agency-edge.service
systemctl restart agency-studio.service
for ((i=0; i<30; i++)); do
  if curl --noproxy '*' --fail --silent --max-time 2 http://127.0.0.1:7463/health | grep -Eq '"service"[[:space:]]*:[[:space:]]*"agency"'; then break; fi
  sleep 1
done
test "$i" -lt 30 || { echo 'Inspect journalctl -u agency-studio.service before enabling public ingress.' >&2; exit 1; }
test "$(curl --noproxy '*' --silent --max-time 3 --output /dev/null --write-out '%{http_code}' http://127.0.0.1:7463/api/state)" = 401 ||
  { echo 'Private state is not protected as expected. Review the host.' >&2; exit 1; }
systemctl restart agency-edge.service
systemctl is-active --quiet agency-studio.service
systemctl is-active --quiet agency-edge.service
echo 'Agency is running on loopback and Caddy has started.'
echo 'From the client run deploy/studio/agency-host doctor https://@DOMAIN@.'
echo 'Pair only after certificate verification succeeds. The owner token stays in /var/lib/agency-studio/owner.token.'

#!/bin/bash
# Uninstall only files created by the Agency host kit. Never erase office data.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
if [ "${1:-}" != --confirm ]; then
  echo 'Run with --confirm on the target Linux host to stop and remove Agency services.'
  echo 'Retains private office data, certificates, service identities and account billing.'
  exit 0
fi
test "$(id -u)" = 0 || { echo 'Root on the target host is required.' >&2; exit 1; }
test "$(cat /etc/agency-studio/managed)" = agency-studio-v1 || {
  echo 'Missing managed installation marker.' >&2
  exit 1
}
touch /etc/agency-studio/removed
for unit in agency-edge agency-studio; do
  file="/etc/systemd/system/$unit.service"
  if [ -f "$file" ]; then
    systemctl disable --now "$unit.service"
    rm -f -- "$file"
  fi
done
systemctl daemon-reload
rm -f -- /etc/agency-studio/ready /etc/agency-studio/Caddyfile /opt/agency-studio/{agency,caddy,provisioned,connect,remove.sh}
rmdir /opt/agency-studio 2>/dev/null || :
echo 'Removed the services. Private office, keys, certificates and host billing remain.'
echo 'Review /var/lib/agency-studio, /var/lib/agency-edge and /etc/agency-studio before decommissioning.'

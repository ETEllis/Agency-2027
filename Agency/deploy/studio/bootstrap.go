// Package hosting emits the same restricted service configuration shipped
// in the operator kit. A request only prepares text; it never provisions a VM.
package hosting

import (
	_ "embed"
	"errors"
	"fmt"
	"regexp"
	"strings"
)

//go:embed agency-studio.service
var officeService string

//go:embed agency-edge.service
var edgeService string

//go:embed Caddyfile
var gateway string

//go:embed remove.sh
var removal string

//go:embed startup.sh
var setup string

//go:embed connect.sh
var connector string

var domainName = regexp.MustCompile(`^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$`)

const Release = "https://github.com/ETEllis/Agency-2027/releases/download/v2.0.0-rc.3"

func file(path, body, mode string) string {
	return fmt.Sprintf("cat > '%s' <<'END_AGENCY_FILE'\n%s\nEND_AGENCY_FILE\nchmod %s '%s'\n", path, strings.TrimRight(body, "\n"), mode, path)
}

func Bootstrap(arch, domain string) (string, error) {
	if arch != "amd64" && arch != "arm64" {
		return "", errors.New("Choose a 64-bit Intel or Arm host.")
	}
	domain = strings.ToLower(strings.TrimSpace(domain))
	if domain != "" && (len(domain) > 253 || !domainName.MatchString(domain) || strings.HasSuffix(domain, ".localhost") || strings.HasSuffix(domain, ".local")) {
		return "", errors.New("Enter a DNS name such as office.example.com or leave it blank for a private network.")
	}
	// All substitutions below are constants or allowlisted values. Auth secrets
	// and invitations are created on the destination, never put in cloud-init.
	s := "#!/bin/bash\nset -euo pipefail\numask 077\nexport PATH=/usr/sbin:/usr/bin:/sbin:/bin\n"
	s += "test \"$(dpkg --print-architecture)\" = '" + arch + "' || { echo 'Selected processor does not match.' >&2;exit 1; }\n"
	s += `if [ -e /etc/agency-studio/removed ] || [ -e /etc/agency-studio/ready ]; then exit 0;fi
test "$(id -u)" = 0
if [ -e /opt/agency-studio/agency ] || [ -e /etc/systemd/system/agency-studio.service ];then
 echo 'An existing installation needs review. No changes made.' >&2
 exit 1
fi
`
	if domain == "" {
		// Private hosts neither install an HTTP proxy nor bind the office to a public address.
		s += strings.Split(setup, "# Extract the signed distribution package")[0]
	} else {
		s += "(\n" + setup + "\n)\n"
	}
	s += "apt-get -y --no-install-recommends install python3\n"
	s += fmt.Sprintf("release='%s'\nasset='Agency-Linux-%s'\n", Release, arch)
	s += `tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 "$release/SHA256SUMS" -o checksums
curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 "$release/$asset" -o "$asset"
awk -v asset="$asset" '$2==asset && length($1)==64 {print $1"  "asset}' checksums > verify
test "$(wc -l <verify)" -eq 1
sha256sum --strict --check verify
install -m 0755 "$asset" /opt/agency-studio/agency
if [ ! -e /etc/agency-studio/key ]; then
  head -c 32 /dev/urandom > /etc/agency-studio/key
  chmod 0400 /etc/agency-studio/key
fi
`
	unit := strings.Replace(officeService, "[Service]", "[Service]\nLoadCredential=office.key:/etc/agency-studio/key", 1)
	s += file("/etc/systemd/system/agency-studio.service", unit, "0644")
	s += file("/opt/agency-studio/remove.sh", removal, "0755")
	s += file("/opt/agency-studio/connect", connector, "0755")
	if domain != "" {
		s += file("/etc/agency-studio/agency.env", "AGENCY_PUBLIC_URL=https://"+domain, "0600")
		s += file("/etc/agency-studio/Caddyfile", strings.ReplaceAll(gateway, "@DOMAIN@", domain), "0644")
		s += file("/etc/systemd/system/agency-edge.service", edgeService, "0644")
	}
	s += `systemctl daemon-reload
systemctl enable --now agency-studio.service
curl --retry-all-errors --retry 6 --max-time 10 -fsS --noproxy '*' http://127.0.0.1:7463/health >/dev/null
test "$(curl --noproxy '*' -s -o /dev/null -w '%{http_code}' http://127.0.0.1:7463/api/state)" = 401
`
	if domain != "" {
		s += "systemctl enable --now agency-edge.service\n"
	}
	s += "touch /etc/agency-studio/ready\necho 'Agency is healthy. In the private host console run sudo /opt/agency-studio/connect to link your device.'\n"
	return s, nil
}

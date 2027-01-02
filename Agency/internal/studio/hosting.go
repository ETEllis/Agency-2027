package studio

import (
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"strings"

	kit "github.com/ETEllis/teamcode/deploy/studio"
)

type hostPlan struct {
	ID, Name, Cleanup, ConsoleURL string
	Steps                         []string
}

func (o *Office) hostGuide(w http.ResponseWriter, r *http.Request) {
	var in struct{ Provider, Arch, Domain string }
	if decodeBody(w, r, &in) != nil {
		fail(w, 400, "Choose a provider, processor and optional domain.")
		return
	}
	var list struct{ Plans []hostPlan }
	if json.Unmarshal(hosting, &list) != nil {
		fail(w, 500, "Hosting options unavailable.")
		return
	}
	for _, plan := range list.Plans {
		if plan.ID != in.Provider {
			continue
		}
		script, err := kit.Bootstrap(in.Arch, in.Domain)
		if err != nil {
			fail(w, 400, err.Error())
			return
		}
		third := "After startup, connect the server to your own Tailscale or WireGuard network. Keep port 7463 private."
		if strings.TrimSpace(in.Domain) != "" {
			third = "Point the domain to your server. Allow HTTPS and certificate verification on 443 and 80. Keep port 7463 private."
		}
		steps := []string{"Check your account’s free allowance, region, network charges and final quote. No server has been created.", "Choose a new dedicated Debian or Ubuntu machine. Place the prepared script in its startup or user data field before approving creation.", third, "Open your private server console and run sudo /opt/agency-studio/connect. Open the one-use link on your device. Verify the connection before handing off a room."}
		if plan.ID == "vps" {
			steps[1] = "Run the reviewed script as administrator on a dedicated Debian or Ubuntu computer you control."
		}
		jsonOut(w, 200, payload{"script": script, "consoleURL": plan.ConsoleURL, "steps": steps, "cleanup": "Run sudo /opt/agency-studio/remove.sh --confirm to remove the service and retain your office. " + plan.Cleanup})
		return
	}
	fail(w, 400, "Choose a supported host.")
}

type localNetwork struct {
	ip   net.IP
	kind string
	vpn  bool
}

func privateOverlay(name string, ip net.IP) (string, bool) {
	v := ip.To4()
	if v == nil {
		return "", false
	}
	tailscale := v[0] == 100 && (v[1]&192) == 64
	switch {
	case tailscale && (strings.HasPrefix(name, "tailscale") || strings.HasPrefix(name, "utun") || strings.HasPrefix(name, "tun")):
		return "Private mesh", true
	case v.IsPrivate() && (strings.HasPrefix(name, "wg") || strings.HasPrefix(name, "wireguard")):
		return "WireGuard", true
	}
	return "", false
}

// Inspect local interface addresses only. Don't contact neighboring devices or
// turn arbitrary VPN interfaces into listening sockets.
func activeNetworks() []localNetwork {
	items, _ := net.Interfaces()
	var found []localNetwork
	for _, i := range items {
		if i.Flags&net.FlagUp == 0 || i.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			ip, _, _ := net.ParseCIDR(a.String())
			ip = ip.To4()
			if ip == nil {
				continue
			}
			if name, ok := privateOverlay(i.Name, ip); ok {
				found = append(found, localNetwork{ip, name, true})
				continue
			}
			if !ip.IsPrivate() || i.Flags&net.FlagPointToPoint != 0 || strings.HasPrefix(i.Name, "utun") || strings.HasPrefix(i.Name, "docker") || strings.HasPrefix(i.Name, "bridge") || strings.HasPrefix(i.Name, "veth") {
				continue
			}
			found = append(found, localNetwork{ip, "Local network", false})
		}
	}
	return found
}
func preferredAddress(mode string) (net.IP, error) {
	found := activeNetworks()
	if mode == "" || mode == "private" || mode == "vpn" {
		for _, n := range found {
			if n.vpn {
				return n.ip, nil
			}
		}
	}
	if mode != "vpn" {
		for _, n := range found {
			if !n.vpn {
				return n.ip, nil
			}
		}
	}
	return nil, errors.New("Connect to a private network before linking.")
}
func (o *Office) networkStatus(w http.ResponseWriter, r *http.Request) {
	name, detail := "", "Choose the same private network on both devices, then check again. Agency never scans the network for other computers."
	for _, n := range activeNetworks() {
		if n.vpn {
			name = n.kind
			detail = "A private interface is available on the office host. Confirm the other device is on the same network before pairing."
			break
		}
		detail = "A local network is available. Use the same Wi-Fi, or connect both devices to a private network to work remotely."
	}
	jsonOut(w, 200, payload{"connected": name != "", "privateNetwork": name, "detail": detail, "links": []payload{
		{"id": "tailscale", "name": "Set up Tailscale", "url": "https://tailscale.com/download"},
		{"id": "wireguard", "name": "Set up WireGuard", "url": "https://www.wireguard.com/install/"},
	}})
}

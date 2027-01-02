#!/bin/bash
# This runs only in a private interactive host console. Never emit owner
# credentials or a live invitation into a provider's cloud-init logs.
set -euo pipefail
umask 077
test -t 1 && test -t 0 || { echo "Open the private server console to link a device." >&2;exit 1; }
test "$(id -u)" = 0 || { echo "Run this from your secure administrator console." >&2;exit 1; }
python3 - <<'PY'
import json,pathlib,urllib.request,urllib.error
root=pathlib.Path("/var/lib/agency-studio")
token=(root/"owner.token").read_text().strip()
opener=urllib.request.build_opener(urllib.request.ProxyHandler({}))
cfg=pathlib.Path("/etc/agency-studio/agency.env")
urls=[line.partition("=")[2] for line in cfg.read_text().splitlines() if line.startswith("AGENCY_PUBLIC_URL=https://")] if cfg.exists() else []
if urls:
    route,body="invite",{"name":"My device","network":"public"}
else:
    route,body="invite",{"name":"My device","network":"private"}
req=urllib.request.Request("http://127.0.0.1:7463/api/setup/"+route,data=json.dumps(body).encode(),headers={"Authorization":"Bearer "+token,"Content-Type":"application/json"})
try:
    with opener.open(req,timeout=10) as response: link=json.load(response)
except urllib.error.HTTPError:
    raise SystemExit("Connect this host to your private network (Tailscale or WireGuard) first, then run connect again.")
print("Single use. Grants owner access. Open on your own device within five minutes.")
print(link["webLink"] if urls else link["link"])
PY

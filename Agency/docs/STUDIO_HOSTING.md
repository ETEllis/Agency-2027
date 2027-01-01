# Run an Agency coordination host

Start with the office on your own machine. A second host is optional. A small Linux VM can coordinate work while a laptop is offline if the VM already has the appropriate jobs, state, permissions and a reachable model. A profile that points at a sleeping Mac cannot perform inference until that Mac returns. Keep large models on suitable hardware or use an explicitly approved remote API.

The hosting kit prepares files locally. It has no cloud account credentials, signup flow, purchase button or resource-creation API. It does not connect two offices automatically. Verify continuity separately before relying on the second host.

## Compare hosting paths

Run the following from the repository root. Python 3.9 or newer and Bash are sufficient for local preparation.

```sh
deploy/studio/agency-host plan
deploy/studio/agency-host plan gcp --json
```

These estimates use US dollars and published terms checked on January 1, 2027. Confirm the actual account, offer expiration, quota, region, capacity, IP address, disks, transfer, backups and checkout total before approving a resource. The plans do not reserve a machine. Account-specific eligibility and capacity are unknown until the provider confirms them.

| Provider | A small coordination host | Verify before creating it |
| --- | --- | --- |
| AWS Lightsail | US Linux Micro with public IPv4, 1 GB memory, 40 GB storage and 2 TB transfer at $7 per month. IPv6-only is $5 when all clients and upstreams support it. | Check [bundle terms](https://docs.aws.amazon.com/lightsail/latest/userguide/amazon-lightsail-bundles.html) and [supported regions](https://docs.aws.amazon.com/general/latest/gr/lightsail.html). Eligible new accounts receive $100 in credits with up to $100 more for eligible activities. The [Free plan](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html) ends at six months or credit exhaustion. A stopped instance [still accrues charges](https://docs.aws.amazon.com/lightsail/latest/userguide/amazon-lightsail-frequently-asked-questions-faq-billing-and-account-management.html). |
| Google Compute Engine | A non-preemptible e2-micro in `us-west1`, `us-central1` or `us-east1`. The [Free Tier](https://docs.cloud.google.com/free/docs/free-cloud-features) uses a pooled monthly instance-hour allowance, 30 GB-months of standard persistent disk and a limited 1 GB outbound allowance with destination exclusions. | Pick a **standard** persistent disk. A standard external IPv4 address is [priced separately](https://cloud.google.com/vpc/network-pricing) at $0.005 per hour, about $3.65 for 730 hours before allowances. The separate eligible trial offers $300 for 90 days. Check the zone and projected bill including networking. |
| Oracle Cloud Infrastructure | In the home region, an eligible A1 Flex with 1 OCPU and 6 GB consumes 744 OCPU-hours and 4,464 GB-hours across a 31-day month. | Oracle's [Always Free allocation](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm) currently includes 1,500 A1 OCPU-hours and 9,000 GB-hours plus 200 GB shared boot and block storage. Verify capacity and the eligible label in your home region. Idle VMs can be reclaimed. The [trial](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier.htm) is a separate offer of up to $300 over 30 days. |
| Existing VPS | A dedicated Ubuntu 24.04 or Debian 12 host with systemd, amd64 or arm64, a verified SSH key, working DNS and capacity for the office state. | Check the host agreement and actual invoice. Retain backups of the private state, budget for network use and verify the OS package source for Caddy. |

The app uses [the same plan data](../internal/studio/hosting.json) at `GET /api/hosting`. Review the [Caddy HTTPS requirements](https://caddyserver.com/docs/automatic-https) for reachable ports and certificates. This kit is for a dedicated machine. For an existing shared ingress, have its administrator route the origin to the authenticated loopback service. Avoid deploying another proxy on occupied ports.

## Prepare locally

Use the Linux executable built for the target CPU. A macOS binary cannot run there. The examples use an ARM64 Oracle target and a placeholder domain. Substitute the actual domain, executable path and a new output directory.

```sh
deploy/studio/agency-host prepare oracle \
  --domain office.example.com --arch arm64 \
  --binary /path/to/agency-linux-arm64 --out ./agency-host-bundle
deploy/studio/agency-host verify ./agency-host-bundle
```

Choose `aws`, `gcp`, `oracle` or `vps`. To review metadata before the binary is available, supply `--sha256` with its known 64-digit SHA-256 and `--arch` instead of `--binary`. This mode reports the executable as missing until you supply it as `agency`. Verification should report `binary: verified` before transfer. The packaged checksum detects changes relative to a trusted manifest. Compare the manifest against your release copy over a separate trusted channel.

The planner checks input names, ELF architecture, generated checksums, cloud-init bootstrap identity, script syntax, service users and loopback binding. If Caddy is installed it also runs `caddy adapt` locally. These checks cannot verify cloud capacity, DNS, public certificates, a Linux boot or your provider account.

## Bring up a host after approval

1. Use a new, dedicated systemd-based Ubuntu 24.04 or Debian 12 VM. Enable a trusted package repository containing Caddy. Select the CPU matching your binary. Use a trusted SSH host key. Avoid privileged instance roles. Set budget alerts and review the final provider price.
2. Provide one bootstrap method from the bundle. AWS accepts `startup.sh` as a [Lightsail launch script](https://docs.aws.amazon.com/lightsail/latest/userguide/lightsail-how-to-configure-server-additional-data-shell-script.html). Google accepts it as the [Linux startup script](https://docs.cloud.google.com/compute/docs/instances/startup-scripts/linux) on a compatible image. For Oracle, supply `cloud-init.yaml` in [instance user data at creation](https://docs.oracle.com/en-us/iaas/Content/Compute/Tasks/updatinginstancemetada.htm). For another VPS, use [cloud-init](https://docs.cloud-init.io/en/latest/reference/modules.html) where supported or run the reviewed startup script on the target yourself. No tokens belong in instance metadata.
3. Restrict SSH to your administration network. Open TCP 80 and 443 for the selected public DNS name in both network and host firewalls. Keep 7463 closed to the network. Configure DNS A and any AAAA records to reach this machine. Wait for the launch script to finish.
4. Inspect the package and transfer it over authenticated SSH. The remote directory must be private to the administrator. The example assumes a new remote directory.

```sh
scp -r ./agency-host-bundle admin@office.example.com:agency-host-bundle
ssh admin@office.example.com
cd agency-host-bundle
sha256sum --check --strict SHA256SUMS
bash apply.sh
```

5. Verify the checksums and server identity before executing an installer as root. If the provider did not run bootstrap, run `sudo bash startup.sh` once on the target. The bootstrap installs certificate and HTTP tools, extracts Caddy from your trusted apt repository, and prepares distinct service accounts. It deliberately leaves the distribution's default Caddy service untouched. Inspect its package version and keep the extracted binary updated through the host's patch process.
6. On the approved target, run the installer and inspect both services.

```sh
sudo bash apply.sh --confirm
systemctl status agency-studio.service agency-edge.service
sudo journalctl -u agency-studio.service -u agency-edge.service --lines=60
```

The office runs as `agency-studio` with state in `/var/lib/agency-studio`. Its only listener is `127.0.0.1:7463`. Caddy runs separately as `agency-edge` with port-binding capability and its own certificate store. The [reverse proxy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) preserves Host and Origin, supplies the HTTPS protocol and forwards WebSocket upgrades. The backend checks Studio credentials. The proxy does not substitute for authentication.

7. Run the public probe from a client. It follows no redirects and sends no credentials. A successful response requires trusted HTTPS, the Agency health response and a 401 from private state without a token.

```sh
deploy/studio/agency-host doctor https://office.example.com
```

8. Retrieve the host owner credential privately through the verified administrative connection. The file is `/var/lib/agency-studio/owner.token`. Avoid terminal recordings, process arguments, issue reports and cloud metadata. Use the host owner account to issue a scoped pairing token for a client. Revoke it when access ends. Leave local-only enabled until you select a permitted model route. If the server has no desktop keyring, use the host's secret manager to supply supported credentials to the service. Keep any private `/etc/agency-studio/agency.env` root-owned with mode 0600, outside the bundle.
9. Send a harmless private test job and confirm the device, task owner, selected model, evidence and approval state. Before disconnecting the Mac, separately verify synchronization, handoff and duplicate suppression. Healthy web ingress alone cannot prove that a cloud worker can resume a task.

## Roll back and remove

Back up private state before upgrading. Keep the last tested binary and installation files. For rollback, verify the prior bundle, check its state-format compatibility and apply that version on the host. Never run two hosts against the same writable state directory.

```sh
deploy/studio/agency-host remove oracle
```

That local command explains the removal. On the target machine, export state, revoke device grants, remove the provider startup script where possible and inspect `sudo /opt/agency-studio/remove.sh`. To remove the running services, use `sudo /opt/agency-studio/remove.sh --confirm`. This disables and removes both managed units and executables. It retains office data, user accounts, private environment configuration and certificate files. A marker in `/etc/agency-studio/removed` prevents startup metadata from reinstalling the services. Review retained data and wipe only assets explicitly selected for decommissioning. Terminate the VM and review any reserved addresses, disks, backups, snapshots and DNS separately. Confirm the resulting provider invoice.

## Offline verification

```sh
python3 deploy/studio/test_host.py
deploy/studio/agency-host doctor http://127.0.0.1:7463
```

The tests use temporary folders, small non-executable ELF fixtures and a loopback server. They check all four plans, input validation, manifests, missing and altered artifacts, bootstrap identity, shell syntax, service boundaries, no-op previews and refusal of exposed or redirected private state. The second command probes a real running local Studio if present. Actual installation, account access, DNS, certificates and inter-host operation require separate evidence.
## What has run privately

The Linux arm64 executable was booted in a disposable Debian guest on a Mac. With the source office process stopped, that guest completed the checkout test and reconciled the artifact bytes after reconnection. See the [handoff result](STUDIO_SYNC.md). The x86-64 binary was inspected and packaged.

A separate loopback test used the same [Caddy reverse proxy](../deploy/studio/Caddyfile) with a private certificate, explicit local bind and automatic certificate management disabled. The health route succeeded, the private state endpoint refused unauthenticated access, the session cookie was Secure, HttpOnly and SameSite Strict, foreign and downgraded origins failed and sign-out revoked the session. Caddy’s [configuration validation](https://caddyserver.com/docs/command-line#caddy-validate) and [TLS options](https://caddyserver.com/docs/caddyfile/directives/tls) describe these checks. Public DNS, automatic certificates, sustained disconnection and account eligibility require their own validation before use.

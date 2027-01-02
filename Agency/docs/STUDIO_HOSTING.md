# Keep working while you’re away

Choose **Keep working while I’m away** in Setup. Start by deciding which computer should do the work.

| What you need | Choose |
| --- | --- |
| Open the same office from another screen at home | Leave the original computer awake on the same Wi-Fi. [Link the other device](STUDIO_SETUP.md#bring-a-second-device). |
| Reach that computer while travelling | **Private network**. Both devices join a network you control. The original office and its models must stay available. |
| Keep work running while the laptop sleeps | **Always-on office**. Use a separate computer or server that can reach its own models. Move only the work you choose. |

An office keeps its own work, schedules, accounts and permissions. An invitation connects a screen to that office. Starting another office leaves the original work where it is. A model running on a sleeping laptop is unavailable even if its address is saved on a server.

## Use a private network

1. Connect both devices to your private network. Setup offers links for [Tailscale](https://tailscale.com/download) and [WireGuard](https://www.wireguard.com/install/). Install and configure the service you choose separately.
2. Choose **Check again**. The check looks at network interfaces on the office computer. It cannot tell whether your phone can reach that computer. Verify both devices are on the same network.
3. On the original office, choose **Link my office** or **Link my device**. On the receiving device, open the private invitation in Agency. Compare the address and any displayed fingerprint with the issuing screen before confirming.
4. Verify a familiar result. Revoke access under **Devices and access** when it’s no longer needed. If the host changes address or certificate, create a fresh invitation.

## Prepare an always-on office

**Preparing the instructions is free.** Agency can generate a setup script for an owner. It never buys a server or enters your cloud account. Creating a machine and approving charges happen in the provider’s console. If someone else manages the server, give them the reviewed installation instructions. Keep your credentials and invitations private.

1. Select AWS Lightsail, Google Compute Engine, Oracle Cloud or your own Linux server. Read the quoted estimate, limits and removal steps. Check the final price in your account, including addresses, storage, traffic and backups. A small server may be enough for coordination while models run elsewhere.
2. Open **Advanced**. Match the processor to the server. Leave the domain blank for private access. For a public HTTPS link, enter a domain you control such as `office.example.com`, with no scheme or path.
3. Choose **Prepare setup** on web, **Prepare installation** on Apple or **Prepare setup instructions** on Android. Review the script before copying or sharing it. Preparing or copying it leaves your current office running as before.
4. **Check release availability before creating a server.** The generated script downloads `SHA256SUMS` and the selected `Agency-Linux-amd64` or `Agency-Linux-arm64` file from the [v2.0.0-rc.3 release location](https://github.com/ETEllis/Agency-2027/releases). The candidate assets may still be unpublished. If unavailable, wait for the release or use the [manual bundle](#prepare-locally) with your own verified Linux executable.

### Install the generated script

These steps are for the server administrator. Use a dedicated new Debian or Ubuntu system with systemd, apt and a matching processor. Confirm the quote before approving a new machine. Restrict administrative access. Review the generated script and supply it as a supported startup script or run it as administrator in the private server console. Keep secrets out of startup data.

- **Private network** — Join the server to the same private network as your device. Keep port 7463 private. The generated installer leaves the public web proxy out. The private invitation uses an additional HTTPS listener on the selected private address. Permit that connection only within your trusted network.
- **Public domain** — Point DNS at the server, confirm ports 80 and 443 are available for certificate validation and HTTPS, and keep 7463 closed to the internet. This option installs a separate Caddy service and sets `AGENCY_PUBLIC_URL`. Wait for the trusted certificate before using a link.

The script checks the selected executable against the release checksum, prepares a service credential on the destination, starts the office on loopback, checks health and verifies that an anonymous state request returns 401. For public access, also run the [public probe](#verify-public-access). A release checksum verifies file integrity against that manifest. Establish trust in the release separately.

Open a private interactive administrator console **on the new host** and run the following command after installation.

```sh
sudo /opt/agency-studio/connect
```

Open the resulting link on your own device within five minutes. This single-use invitation grants full owner access. The private route opens in a native Agency client. A configured public domain yields an HTTPS invitation. Confirm the named host. If the invitation expires, run the command again. Never post its output in a ticket, chat or screenshot.

### Check before leaving

Confirm the new office’s name and rooms. Connect and test a model there. Send a harmless brief, inspect its result on your second device and check that you can revoke access. An invitation from the original computer still returns to the original office. Use the invitation issued by the new server to reach its office.

For existing work, follow the [two-office handoff](STUDIO_SYNC.md). Wait for the receiving office to acknowledge the saved work and take responsibility before resuming. Recheck the selected model, tools, permissions and budget on the receiving host. Review [schedules](STUDIO_OPERATIONS.md#keep-doing-this) and delivery authority separately. Pause overlapping schedules before enabling work on another host.

## Manual administrator workflow

The steps below use a locally prepared bundle, a public domain and a Linux executable you supply. The manual bundle has its own bootstrap and installation steps. The `connect` helper above belongs to the generated script. Use one installation path per machine.

## Compare hosting paths

Run the following from the folder containing `go.mod`. Python 3.9 or newer and Bash are sufficient for local preparation.

```sh
deploy/studio/agency-host plan
deploy/studio/agency-host plan gcp --json
```

The plan data is a dated estimate in US dollars. Check eligibility, quota, region, expiration and the actual provider quote before approving any resources. The planner makes no reservation.

| Provider | Suggested starting point | Check with the provider |
| --- | --- | --- |
| AWS Lightsail | Linux Micro with a compatible network option | [Bundle terms](https://docs.aws.amazon.com/lightsail/latest/userguide/amazon-lightsail-bundles.html), [regions](https://docs.aws.amazon.com/general/latest/gr/lightsail.html), [Free plan](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html) and [billing for stopped instances](https://docs.aws.amazon.com/lightsail/latest/userguide/amazon-lightsail-frequently-asked-questions-faq-billing-and-account-management.html) |
| Google Compute Engine | Non-preemptible e2-micro and standard persistent disk | [Eligible regions and usage allowances](https://docs.cloud.google.com/free/docs/free-cloud-features), [network and address pricing](https://cloud.google.com/vpc/network-pricing) |
| Oracle Cloud Infrastructure | A1 Flex with an arm64 executable | [Always Free capacity and shared quotas](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm) and [trial terms](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier.htm) |
| Existing VPS | Dedicated Ubuntu 24.04 or Debian 12 host with systemd, amd64 or arm64 | Actual invoice, DNS, backups, SSH access, available ports, OS package source and storage |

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

The office runs as `agency-studio` with state in `/var/lib/agency-studio`. The primary listener is `127.0.0.1:7463`. Opting into private invitations adds a listener on a private network interface. Caddy runs separately as `agency-edge` with port-binding capability and its own certificate store. The [reverse proxy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) preserves Host and Origin, supplies the HTTPS protocol and forwards WebSocket upgrades. The backend checks Studio credentials. The proxy does not substitute for authentication.

### Verify public access

Run the public probe from a client. It follows no redirects and sends no credentials. A successful response requires trusted HTTPS, the Agency health response and a 401 from private state without a token.

```sh
deploy/studio/agency-host doctor https://office.example.com
```

For the generated installer, return to [the private console and one-use invitation](#install-the-generated-script). For the manual bundle, use the host owner credential privately through the verified administrative connection. The file is `/var/lib/agency-studio/owner.token`. Avoid terminal recordings, process arguments, issue reports and cloud metadata. Use the host owner account to issue a scoped pairing token for a client. Revoke it when access ends. Leave local-only enabled until you select a permitted model route. If the server has no desktop keyring, use the host's secret manager to supply supported credentials to the service. Keep any private `/etc/agency-studio/agency.env` root-owned with mode 0600, outside the bundle.
Send a harmless private test job and confirm the device, task owner, selected model, evidence and approval state. Before disconnecting the Mac, separately verify synchronization, handoff and duplicate suppression. Healthy web ingress alone cannot prove that a cloud worker can resume a task.

## Roll back and remove

Back up private state before upgrading. For a generated installation, protect the service key at `/etc/agency-studio/key` separately with your backup plan. Keep it out of the public bundle. Keep the last tested binary and installation files. For rollback, verify the prior bundle, check its state-format compatibility and apply that version on the host. Never run two hosts against the same writable state directory.

```sh
deploy/studio/agency-host remove oracle
```

That local command explains the removal. For either managed installation path, removing the software leaves the provider account and its charges in place. On the target machine, export state, revoke device grants, remove the provider startup script where possible and inspect `sudo /opt/agency-studio/remove.sh`. To remove the running services, use `sudo /opt/agency-studio/remove.sh --confirm`. This disables and removes the managed services and executables that were installed. It retains office data, user accounts, private environment configuration and certificate files. A marker in `/etc/agency-studio/removed` prevents startup metadata from reinstalling the services. Review retained data and wipe only assets explicitly selected for decommissioning. Terminate the VM and review any reserved addresses, disks, backups, snapshots and DNS separately. Confirm the resulting provider invoice.

## Offline verification

```sh
python3 deploy/studio/test_host.py
deploy/studio/agency-host doctor http://127.0.0.1:7463
```

The tests use temporary folders, small non-executable ELF fixtures and a loopback server. They check all four plans, input validation, manifests, missing and altered artifacts, bootstrap identity, shell syntax, service boundaries, no-op previews and refusal of exposed or redirected private state. The second command probes a real running local Studio if present. Actual installation, account access, DNS, certificates and inter-host operation require separate evidence.

## What has run privately

Two private trials used separate macOS and Debian arm64 offices on the same physical Mac. A Linux guest resumed one assignment using a private model service on the Mac. Another trial completed a checkout rehearsal using only the guest compiler. The original office process was stopped during completion. The offices later reconciled the same files and each assignment had one completion event. A room-restricted browser could read the finished result and lost access after revocation.

These trials exercised a process outage and [office handoff](STUDIO_SYNC.md). They did not test a powered-off Mac, a physical phone, a public network or a purchased server.

A separate loopback test used the same [Caddy reverse proxy](../deploy/studio/Caddyfile) with a private certificate, explicit local bind and automatic certificate management disabled. The health route succeeded, the private state endpoint refused unauthenticated access, the session cookie was Secure, HttpOnly and SameSite Strict, foreign and downgraded origins failed and sign-out revoked the session. Caddy’s [configuration validation](https://caddyserver.com/docs/command-line#caddy-validate) and [TLS options](https://caddyserver.com/docs/caddyfile/directives/tls) describe these checks. Public DNS, automatic certificates, sustained disconnection and account eligibility require their own validation before use.

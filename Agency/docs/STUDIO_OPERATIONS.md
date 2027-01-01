# Running the office

## Local installation and upgrade

Use Go 1.24 or later. From a reviewed checkout, run `scripts/install-studio`. This builds a local executable, computes its checksum and atomically selects it via `~/.agency/bin/agency-studio`. It leaves the existing `agency`, `teamcode`, repository and command-line configuration alone. Pass `--binary /path/to/agency` to install an already reviewed build or `--dir /alternate/private/path` to choose an entirely separate installation. The printed launch command includes the correct data directory. To open walk-up setup with the creative team, add `--open --team launch`.

Before an upgrade, stop the office and back up the entire private directory including the SQLite database and any journal. An upgrade from the original terminal starts a Studio office alongside that existing runtime. It does not silently import old chat content, grants, environment variables or private keys. The original coding shell, Redis office, daemons and Director remain available. Studio uses the same Go module, Director ticket and ledger packages, GIST interpreter and provider routing interface, and maintains its own project journal. Existing legacy sessions remain in their own store.

To roll back an executable, stop the host and run `scripts/install-studio --rollback` with the same install root. This selects the previously installed build after verifying its digest. It never rolls back work. Restore a data backup separately only if the selected version cannot read the new format. Keep the new data before doing that.

## First assignment

1. Run `agency studio serve --open` from the chosen build. For a source installation, substitute `~/.agency/bin/agency-studio` for `agency`. Use `--home` or `AGENCY_STUDIO_HOME` to select the same directory for every local CLI command.
2. Choose a preset and read its expected result and access in the composer. Checkout rehearsal exercises an actual failed test and recovery with no provider. All inference-based presets need a model.
3. Open **Settings → Models**. Add an installed model or a hosted endpoint. Use **Find models** and **Test model**. Discovery only confirms listing and authorization. Testing actually requests a small generation and can count against a plan or provider allowance.
4. Give the team a brief, follow Team or Time, and open a finished file through Output. Review decisions remain pending until an authorized owner acts.
5. Open `agency studio tui` to follow the same work from a terminal. Use the new project command before pasting unrelated material into a shared room.

## Models and permissions

Local-only policy starts enabled. A loopback HTTP endpoint must be controlled by the user and actually perform local inference. Agency cannot detect every hidden upstream inside an arbitrary local proxy. Known cloud model tags are blocked by the local policy. MLX, LM Studio, Ollama and compatible profiles have separate model IDs and settings. A custom remote endpoint requires HTTPS. API keys provided in settings are scoped to the selected provider and endpoint in the platform keyring. If no keyring is available, the credential operation fails. Official hosted endpoint adapters also recognize the corresponding host environment variable.

For ChatGPT account usage, sign into the official client with `codex login`, check `codex login status`, then add a Codex profile. The host uses that client's own catalog and runs a constrained, ephemeral read-only request. An API key, desktop model picker or logged-in browser cannot establish which model a particular CLI supports. A profile with no applicable effort control records default or unsupported. Only the dedicated profile test can probe an explicit effort rejection. Never rely on model input alone to enable an operation.

A profile ID can belong to a team member, a job or a speaking lane. The model switch action selects a new profile for unfinished work. Reassigning a job participant narrows that position's rights to the shared subset of grants and uses job-only memory. Select source attachments only in a private room. Those jobs require a local-only office and local model profiles.

A token budget is a per-job inference limit, separate from a provider subscription. Before a bounded call, the host reserves an input allowance plus the maximum output. It replaces the reservation with reported use when the provider returns a receipt. Missing receipts keep their reserve. Overhead, tokenization and price metadata vary. A cost estimate needs user-supplied rates per million tokens. The CLI adapter cannot enforce a per-call generation ceiling and refuses bounded jobs.

## Decisions and recovery

The default personal room is private. A handoff copies only the explicitly selected text. A job can be paused, revised, resumed or canceled. On process interruption, the host recovers in-flight jobs as paused. Inspect unfinished work before resuming. A revision invalidates stale workers. Files already committed to the journal remain available. An alternative created from the timeline receives the artifacts through the selected event. Use **Compare with parent** on a completed branch to inspect and explicitly adopt its result without discarding the previous result.

A worker can propose a change to a goal through a structured challenge. Review the previous and proposed goal. Changing a model never approves a goal, message or publication. If evidence invalidates a draft, decline with specific feedback. The relevant contributors reopen work and retain superseded evidence.

## Deployment and pairing

For a private network, supply a valid certificate and key with `--cert` and `--key`, or use `--pin` on a dedicated host and verify the fingerprint independently. Keep the token out of URLs, issue a credential for each device, select only the rooms it needs and revoke it in Settings. The owner-only exchange and grant operations require an owner device. Keep the original owner token on the host. Public hosting needs its own domain, access policy and deployment approval. The [host guide](STUDIO_HOSTING.md) documents removal as well as setup.

For offline continuity follow [the two-host protocol](STUDIO_SYNC.md). A handoff is incomplete until the peer has acknowledged the same checkout and received ownership. No automatic data transfer or cloud signup occurs. If a local model lacks a counterpart, the new host has to select an eligible profile.

## Troubleshooting

- A connection failure at startup usually means the selected server isn't running, the address is wrong or the bearer token has expired or been revoked. Check `/health` and the selected private directory.
- A local recognition failure calls for an installed voice and a compatible local speech model. See [voice setup](STUDIO_VOICE.md).
- If a system runs out of disk, stop the memory-heavy work. Keep the office directory and journal together. A build cache located on another volume does not relocate OS swap.
- If the checkout display shows a failure followed by completion, inspect the ledger at the selected event and the final artifact separately. Those views describe different steps.

## Following a source

The Research desk's Investigator and Critic, and the Scout partners in the ten-role formation, have a narrow search operation. For a long authorized message or an authorized upstream contribution, the office looks for words in the current brief, selects matching passages within the existing context allowance and records line references. Open the search event and its cause to inspect the original source. If nothing matches, the office uses the normal opening excerpt. The search cannot open a file by path, browse the web or reach a different room.

The active specialist's own prompt and bundled instructions remain in effect when a preset supplies a format. Model response limits, budgets and room permissions still apply. A provider finishing at its output limit can leave a partial file for inspection. Review the cap before retrying.


## Sound and touch

Choose **Appearance → Feedback** in the browser. Turn sounds and touch feedback on or off separately, select a cue and use Preview. A web browser may require a tap or key press before allowing sound. Touch feedback is available only on devices exposing the Vibration API. Native Apple and Android clients have independent controls in Settings. A device may silence a cue or omit haptics.

The Studio terminal starts quiet. Enter `/sound on` to use local audio for this session or `/sound off` to mute. Set `AGENCY_TUI_SOUNDS=1` to start with sound on. The terminal uses the installed macOS audio player or a system PulseAudio or ALSA player on Linux. If one is unavailable, the text status still works. No remote sound command or path is accepted.

A fresh journal snapshot and an interrupted connection establish a baseline. Playing the event history never re-announces a completion. The last selected event, its text and associated files remain available with sound off.

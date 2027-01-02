# Running the office

If you have the app, [choose a model and send a first brief](STUDIO_SETUP.md). Come back here to reuse work, add a note, keep an office running or recover an interruption.

## Add a photo or recording

Use one small file for your first try. Ask “Which objects are visible on the table?” Check the suggested answer against the photo. Correct names, numbers and uncertain details before adding the text.

| Where you’re working | How to add the note |
| --- | --- |
| Android with its own office | Choose **Field notes → Describe a photo** or **Transcribe a WAV**. Pick the file, edit the observation and choose **Add to brief**. |
| Apple app | Open the notebook beside Refresh. Choose a photo or recording where supported. Read or transcribe it on the device. Edit the suggestion, choose **Add to field notes**, then **Make brief**. |
| Browser connected to a compatible office | Select the downloaded default model, then **Add a photo** or **Add a photo or recording**. Choose the file, press **Analyze**, edit the result and choose **Add text to brief**. |

For downloaded models, select **Qwen3.5 0.8B** for a photo or **Liquid LFM3 Omni 2B** for a photo or English recording. Make it the active default. Eligible Apple devices can also describe photos with Apple Intelligence. If the option is missing, check the model, the active office and owner access.

For compatibility across clients, use a JPEG or PNG up to 6 megapixels and 4,096 pixels per side, or a 16-bit PCM WAV of up to 30 seconds, mono or stereo, 8–48 kHz. Keep the file at or below 5 MiB. Apple can prepare some other media locally. Shorten or resize files that fail a check.

**Check where the office runs.** A browser connected to another computer sends the selected file to that office’s local model for analysis. Android’s Field Notes require its on-device office. Apple’s local reader works on the device. The approved text becomes part of the draft. When you press **Go**, the selected room, team and model can receive that text, including an online model if you chose one.

## Keep doing this

Start with a completed assignment that you would like to run again. For example, turn a one-off project summary into a weekly update that calls out what changed since the last result.

1. As an owner, open the original result and choose **Keep doing this**. Review the room, team, models, files and token budget. Edit the instructions for future runs.
2. Choose **Only when I ask** for manual runs, a time such as every week, or a room event. Check the time zone and first run. Where offered, set the start and end of quiet hours together. Choose **Save paused** if you want to review it later.
3. Save. Before allowing automatic runs, review the confirmation, including every hosted specialist. Each run can share approved context and use credits. The token limit applies separately to each run.
4. Open **Schedules** in the browser or **Settings → Schedules and triggers** on mobile. Run a manual assignment there. Pause future work, edit the linked schedule or confirm resumption there too. Check any run already in progress separately.

The office saves the schedule across restarts. Events from a pause do not trigger a linked schedule when you resume it. A linked schedule waits for the previous run to finish. Quiet hours also block manual starts. Each run uses the original assignment’s approved files and can refer to the latest completed result. The original stays available. The schedule keeps the original revision, room, team, model configuration, access and budget. It cannot inherit a delivery approval. A verified incoming contact can trigger approved instructions where supported. The message and sender stay private in [Contact Desk](STUDIO_CONTACT.md).

If the option is missing, open the original completed assignment in the office that owns it. Guests, jobs created by a schedule and transfers in progress are ineligible. If a repeat stops, inspect the previous run and any changes to membership, models, access or ownership. Resolve the issue and review a new completed result if the original permissions have changed. A failed or canceled run needs review before another attempt.

**The office must be running when work is due.** A phone or browser tab can be suspended. A linked device can close while an independent office computer stays awake. For unattended work, [choose a host](STUDIO_HOSTING.md) that can reach every required model. Schedules stay with the office that created them.

## Restart or reconnect

If a connection drops, reopen the same office and check the assignment before pressing **Go** again. A lost reply can hide a successful submission. After an office process stops, inspect paused work and the last saved file before resuming. For a contact marked uncertain, [reconcile the provider receipt](STUDIO_CONTACT.md#delivery-contract-and-recovery) before attempting another send.

## Local installation and upgrade

These instructions are for people running their own computer office. In a source checkout, run commands from the folder containing `go.mod`. A standard Go build can connect to model services and run the checkout rehearsal. The full local download option requires a build with the model engine enabled.

Use Go 1.24 or later. From a reviewed checkout, run `scripts/install-studio`. This builds a local executable, computes its checksum and atomically selects it via `~/.agency/bin/agency-studio`. It leaves the existing `agency`, `teamcode`, repository and command-line configuration alone. Pass `--binary /path/to/agency` to install an already reviewed build or `--dir /alternate/private/path` to choose an entirely separate installation. The printed launch command includes the correct data directory. To open the browser with the creative team, add `--open --team launch`.

For the local engine on an arm64 Mac, install CMake and Ninja. Set `OUTPUT` to the absolute path of a writable build directory outside the source tree. For a native Linux build use `linux` in place of `mac` in both commands. The build script fetches and checks a pinned llama.cpp archive. Keep downloaded model files separate from the source checkout.

```bash
: "${OUTPUT:?Set OUTPUT to an absolute build directory}"
scripts/build-local-engine mac "$OUTPUT/engine"
source scripts/local-engine-env mac "$OUTPUT/engine"
go build -buildvcs=false -trimpath -tags agencyllama -o "$OUTPUT/agency" .
scripts/install-studio --binary "$OUTPUT/agency" --open
```

For the standalone in-tab edition, use a recent Node.js installation with npm and the Go toolchain. In `clients/browser` run `npm ci` and then `AGENCY_APP_OUTPUT="$OUTPUT/desk" npm run build`. Serve that directory over HTTPS or loopback. This is a separate office. Keep one tab open and save important files outside browser storage.

Before an upgrade, stop the office and back up the entire private directory including the SQLite database and any journal. An upgrade from the original terminal starts a Studio office alongside that existing runtime. It does not silently import old chat content, grants, environment variables or private keys. The original coding shell, Redis office, daemons and Director remain available. Studio uses the same Go module, Director ticket and ledger packages, GIST interpreter and provider routing interface, and maintains its own project journal. Existing legacy sessions remain in their own store.

To roll back an executable, stop the host and run `scripts/install-studio --rollback` with the same install root. This selects the previously installed build after verifying its digest. It never rolls back work. Restore a data backup separately only if the selected version cannot read the new format. Keep the new data before doing that.

## First assignment from a computer host

1. Run `agency studio serve --open` from the chosen build. For a source installation, substitute `~/.agency/bin/agency-studio` for `agency`. Use `--home` or `AGENCY_STUDIO_HOME` to select the same directory for every local CLI command.
2. Choose a preset and read its expected result and access in the composer. Checkout rehearsal exercises an actual failed test and recovery with no provider. All inference-based presets need a model.
3. Open **Settings → Models**. Add an installed model or a hosted endpoint. Use **Find models** and **Test model**. A listing can come from a saved connection. It cannot establish current permission to generate a reply. Testing actually requests a small generation and can count against a plan or provider allowance.
4. Give the team a brief, follow Team or Time, and open a finished file through Output. Review decisions remain pending until an authorized owner acts.
5. Use `agency studio setup` to reopen the setup page for a running local office, or `agency studio tui` to follow the work from a terminal. The terminal also accepts `/setup`. Use the new project command before pasting unrelated material into a shared room.

## Models and permissions

Local-only policy starts enabled. A loopback HTTP endpoint must be controlled by the user and actually perform local inference. Agency cannot detect every hidden upstream inside an arbitrary local proxy. Known cloud model tags are blocked by the local policy. MLX, LM Studio, Ollama and compatible profiles have separate model IDs and settings. A custom remote endpoint requires HTTPS. Model API keys in settings are scoped to the selected provider and endpoint. The host needs a working credential store, such as the system keyring, an embedded device vault or the managed Linux service’s credential store. Official hosted endpoint adapters also recognize the corresponding host environment variable.

For [ChatGPT sign-in](STUDIO_SETUP.md#chatgpt) on a supported local owner client, follow the browser approval. For the separate Codex route, sign into the official client with `codex login`, check `codex login status`, then add a Codex profile. This route uses that client’s own catalog and runs a constrained, ephemeral read-only request. An API key, desktop model picker or logged-in browser cannot establish which model a particular CLI supports. A profile with no applicable effort control records default or unsupported. Only the dedicated profile test can probe an explicit effort rejection. Never rely on model input alone to enable an operation.

A profile ID can belong to a team member, a job or a speaking lane. The model switch action selects a new profile for unfinished work. Reassigning a job participant narrows that position's rights to the shared subset of grants and uses job-only memory. Select source attachments only in a private room. Those jobs require a local-only office and local model profiles.

A token budget is a per-job inference limit, separate from a provider subscription. Before a bounded call, the host reserves an input allowance plus the maximum output. It replaces the reservation with reported use when the provider returns a receipt. Missing receipts keep their reserve. Overhead, tokenization and price metadata vary. A cost estimate needs user-supplied rates per million tokens. The CLI adapter cannot enforce a per-call generation ceiling and refuses bounded jobs.

## Decisions and recovery

The default personal room is private. A room-to-room message handoff copies only the explicitly selected text. A [transfer between independent offices](STUDIO_SYNC.md) carries additional assignment records and files. A job can be paused, revised, resumed or canceled. On process interruption, the host recovers in-flight jobs as paused. Inspect unfinished work before resuming. A revision invalidates stale workers. Files already committed to the journal remain available. An alternative created from the timeline receives the artifacts through the selected event. Use **Compare with parent** on a completed branch to inspect and explicitly adopt its result without discarding the previous result.

A worker can propose a change to a goal through a structured challenge. Review the previous and proposed goal. Changing a model never approves a goal, message or publication. If evidence invalidates a draft, decline with specific feedback. The relevant contributors reopen work and retain superseded evidence.

## Deployment and pairing

For a private network, supply a valid certificate and key with `--cert` and `--key`, or use `--pin` on a dedicated host and verify the fingerprint independently. Keep the token out of URLs, issue a credential for each device, select only the rooms it needs and revoke it in Settings. The owner-only exchange and grant operations require an owner device. Keep the original owner token on the host. Public hosting needs its own domain, access policy and deployment approval. The [host guide](STUDIO_HOSTING.md) documents removal as well as setup.

For offline continuity follow [the two-host protocol](STUDIO_SYNC.md). A handoff is incomplete until the peer has acknowledged the same checkout and received ownership. No automatic data transfer or cloud signup occurs. If a local model lacks a counterpart, the new host has to select an eligible profile.

## Troubleshooting

- A connection failure at startup usually means the selected server isn't running, the address is wrong or the bearer token has expired or been revoked. Check `/health` and the selected private directory.
- If you can hear replies but dictation fails, check microphone permission and the selected recognizer. If text appears without sound, check playback and the installed voice. See [voice setup](STUDIO_VOICE.md).
- If a system runs out of disk, stop the memory-heavy work. Keep the office directory and journal together. A build cache located on another volume does not relocate OS swap.
- If the checkout display shows a failure followed by completion, inspect the ledger at the selected event and the final artifact separately. Those views describe different steps.

## Following a source

The Research desk’s Investigator and Critic, and the Scout partners in the ten-role formation, have a narrow search operation. For a long authorized message or an authorized upstream contribution, the office looks for words in the current brief, selects matching passages within the existing context allowance and records line references. Open the search event and its cause to inspect the original source. If nothing matches, the office uses the normal opening excerpt. The search cannot open a file by path, browse the web or reach a different room.

The active specialist's own prompt and bundled instructions remain in effect when a preset supplies a format. Model response limits, budgets and room permissions still apply. A provider finishing at its output limit can leave a partial file for inspection. Review the cap before retrying.


## Sound and touch

Choose **Appearance → Feedback** in the browser. Turn sounds and touch feedback on or off separately, select a cue and use Preview. A web browser may require a tap or key press before allowing sound. Touch feedback is available only on devices exposing the Vibration API. Native Apple and Android clients have independent controls in Settings. A device may silence a cue or omit haptics.

The Studio terminal starts quiet. Enter `/sound on` to use local audio for this session or `/sound off` to mute. Set `AGENCY_TUI_SOUNDS=1` to start with sound on. The terminal uses the installed macOS audio player or a system PulseAudio or ALSA player on Linux. If one is unavailable, the text status still works. No remote sound command or path is accepted.

A fresh journal snapshot and an interrupted connection establish a baseline. Playing the event history never re-announces a completion. The last selected event, its text and associated files remain available with sound off.

# Agency 2.0.0-rc.2

The shared office can accept an assignment, record its handoffs, move a checkpoint between two trusted hosts and preserve a disagreement for review. It packages a web app in the Go host and includes separate SwiftUI and Android projects.

## What the build checks establish

| Surface | Check | Remaining boundary |
| --- | --- | --- |
| Go / terminal | Build, tests, vet, terminal session with the connected host. Legacy Redis, Overmind, IPC and bulletin checks exercised on macOS. | The legacy shell and Studio have distinct sessions. Use the Studio commands for the shared journal. |
| Web | Chromium layout and accessibility checks, WebKit campaign checks, light/dark palettes, linked Team and Time views, microphone-track teardown and keyboard navigation. | Automated checks do not establish screen-reader behavior on every device. |
| Mac | Native Release app, local ad hoc seal, embedded host, model discovery, authenticated startup and recovery after normal quit and forced termination. 55 Swift tests passed. | Distribution still requires Developer ID and notarization. |
| iPhone and iPad | The universal arm64 build supports both device families. A development-signed iPad installation opened its embedded office, loaded setup and linked to a Mac using a one-use invitation. | Real iPhone and folding hardware still need verification. No distribution profile is included. |
| Android | Gradle and SDK builds for SDK 37.2, target 37, minimum 29. Android framework tests cover 19 cases, including automatic discovery and voice setup. Libraries for arm64 and x86-64 are included in the development APK. | Physical devices and distribution signing remain unverified. |
| Speech | Local synthesis and whisper.cpp, a real streamed local-model interruption, stale-turn tests and controlled browser input. | Hosted providers use protocol fixtures unless explicitly identified. No human speech or production latency claim. |
| Sound and touch | Nine original mono cues. Tests cover cue contents, permission and foreground gates, voice priority and replay suppression. | Browser haptics require vibration support. Hardware feel, silent-mode behavior and volume need device checks. |
| Providers | Installed Ollama, CPU-compatible endpoint and Codex account inference tested. Other adapters exercised with protocol fixtures. | Eligibility, limits, prices and support vary by account, client and model. |
| Hosting | Linux x86-64 and ARM64 binaries cross-built. The ARM64 host finished a checkout with its Mac source process stopped. Four offline provisioning plans were checked with real ELF files. A private Caddy instance served the office over TLS. | Live capacity, certificates, billing and deployment on a remote VPS require an authorized account. |
| Communication | Synthetic webhooks and local sandbox recipients, manual authority, rate and duplicate checks. | No external messages or phone calls. No live phone or mail identity is bundled. |
| Launch | Six recorded contributions, original copy, redacted event stream, eight MP4 renders, browser-tested replay, download and empty team handoff. | The spot is a collaboration. The working copy and launch materials await owner review. |

### Build scope

The Apple verification environment ran macOS 27.3 and Xcode 27.0. The local Mac and private iPad development builds have separate signatures. The device build embedded the same office engine as the desktop. The complete guided setup flow is documented in [Setup](STUDIO_SETUP.md).

The six-role launch job is separate from the ten-pair checkout rehearsal. Its actual redacted ledger, optical role icons, authored captions and film are under [launch](../launch/README.md). The co-produced film shows the founder's lettering decision. Acceptance of the campaign and permission to distribute it are still separate.

## Reproduction

From a source checkout, build with the release version printed in the executable.

```sh
go build -buildvcs=false -trimpath -ldflags="-s -w -X github.com/ETEllis/teamcode/internal/version.Version=2.0.0-rc.2" -o agency .
./agency --version
go vet ./...
go test -count=1 ./...
AGENCY_BIN="$PWD/agency" scripts/studio-continuity
scripts/live-release-proof --log-dir .tmp/release-proof
```

The continuity command runs two disposable hosts. It tests rejection of a mistaken target, cancellation before a grant, owner shutdown, peer continuation, reattachment, duplicate replay and artifact integrity. The legacy multi-process test starts its own temporary Overmind session. Use an isolated development environment without another Redis server occupying port 6379 for that check.

For a private combined rehearsal, configure local speech recognition as described in [the voice guide](STUDIO_VOICE.md). Supply two actual model IDs served by one local OpenAI-compatible streaming endpoint. The exercise uses synthesized speech and programmatic approval in disposable rooms. It never acts on the production office.

```sh
scripts/studio-journey.py --binary ./agency --endpoint http://127.0.0.1:8080/v1 \
  --model "$FAST_MODEL" --review-model "$REVIEW_MODEL"
```

## Delivery controls

The new verification workflow has read-only repository access. Review packaging is manually triggered. Repository CI is not authorized to publish to app stores, repositories or package registries. Confirm the target, exact diff and approved channels before making a release. Preserve the original author notice, font licenses and third-party notices in all release archives.

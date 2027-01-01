# How Agency fits together

One host owns a Studio office. The browser, terminal and paired apps observe that office through authenticated requests. A change is recorded before clients present it as work. Model output and tool permission are different things.

[First run](README.md#run-agency) · [Operator guides](docs/README.md) · [Verification](CONTRIBUTING.md)

## Follow a request

| Start with | Look in | What to trace |
| --- | --- | --- |
| A brief | [Command entry](cmd/studio.go) and [HTTP handler](internal/studio/http.go) | Session, room access, command and receipt |
| A recorded change | [Office store](internal/studio/store.go) and [wire types](internal/studio/types.go) | Revision, journal and snapshot |
| The selected model | [Profile routing](internal/studio/models.go) | Local policy, adapter, effort and streamed results |
| A spoken turn | [Office bridge](internal/studio/speech.go) and [voice service](internal/studiovoice) | Voice routes, transcript, cancellation and review |
| A message | [Communications](internal/studiocomms) | Inbound data, approval and outbound effects |
| A second host | [Sync guide](docs/STUDIO_SYNC.md) | Peer identity, checkpoints, conflicts and execution ownership |
| A client render | [Browser](internal/studio/web), [terminal](cmd/studio_tui.go), [Apple](desktop/Agency) or [Android](clients/android) | Job ID, event ID and team snapshot |

## Change an interface

The Go executable embeds the browser application. Build it again after changing a web asset. The standalone [campaign](launch/README.md) loads on an explicitly enabled loopback path. Its files are allowlisted in [the preview handler](cmd/studio_landing.go). Keep the public replay and private room separate.

To extend the wire format, start with the Go types and add a test for an older snapshot. Check the corresponding Swift decoder and Android JSON readers. Test an empty office, a restricted participant and a populated room. Never make access depend on whether a client hides a button.

For voice, exercise the path where a user starts speaking during a reply. Interrupting the outgoing stream and stopping microphone capture must work even when motion and interface audio are disabled. A speech transcript needs a separate user action to become an assignment.

## Original terminal

The original shell, distributed workers, Director, Redis and IPC remain available. The [terminal guide](docs/TERMINAL_V1.md) documents those commands. Studio has its own journal and uses the existing Agency routing and work primitives. Older terminal sessions stay in their original store. The historical [blueprint](AGENCY_BLUEPRINT.md) describes the original architecture.

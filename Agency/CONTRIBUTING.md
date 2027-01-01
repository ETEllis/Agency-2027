# Contributing to Agency

Start with one job a person should be able to finish. Include the shortest way to reproduce the problem and the evidence that the change solves it. If a smaller team or a local model works just as well, that is useful evidence too.

## Start clean

Use Go 1.24 or later. Run these commands in the repository root.

```sh
go mod verify
go vet ./...
go test ./...
go build -trimpath -o agency .
```

For UI work, open an isolated office. The commands below use a private temporary directory and print its location so you can reopen it later.

```sh
export AGENCY_STUDIO_HOME="$(mktemp -d)"
printf '%s\n' "$AGENCY_STUDIO_HOME"
./agency studio serve --open --site "$PWD/launch/site"
```

The [checkout rehearsal](README.md#try-to-buy-a-hat) works without a model. Keep all pairing tokens, logs and room data out of your changes.

## Verify the part you changed

| Work | Check |
| --- | --- |
| Host or routing | `go test -race ./internal/studio ./internal/studiovoice ./internal/studiocomms ./cmd` |
| Web UI | Rebuild the host, then run the [browser tests](tests/browser/README.md). Check keyboard focus, both appearances and Reduce Motion. |
| Voice | [Local input and playback](docs/STUDIO_VOICE.md). Include interruption and muted output. Avoid sending live data to a hosted service from a test. |
| Apple | [Xcode and Swift tests](docs/STUDIO_APPLE.md). Try resizing during an unfinished brief and a selected event. |
| Android | [Gradle, SDK and framework tests](docs/STUDIO_ANDROID.md). Include a compact display, a wider one and larger text. |
| Replication | `AGENCY_BIN="$PWD/agency" scripts/studio-continuity` on two temporary offices. |
| Original terminal | `scripts/release-smoke` plus [live checks](RELEASE_CHECKLIST.md) for changes to Redis, IPC, Overmind or the daemons. |
| Branding | [Regeneration steps](brand/README.md). Check the icon, wordmark, device clients and launch material together. |

## Before sharing

Keep a change focused. Format edited Go files with `gofmt`. Explain any permission or data migration change. Separate automated tests, controlled fixtures and what you personally verified on a device. Remove personal details from screenshots and reports. Keep generated credentials, private keys, signed packages and office contents outside the repository.

See [security reporting](SECURITY.md) for sensitive findings and [the source guide](HANDOFF.md) for the main entry points.

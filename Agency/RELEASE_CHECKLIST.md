# Release checklist

A candidate can be reviewed from source. Distribution starts only after the maintainer approves the exact version, artifacts and destination.

[Release notes](docs/STUDIO_RELEASE.md) · [Source guide](HANDOFF.md) · [Installation and recovery](docs/STUDIO_OPERATIONS.md)

## Source and behavior

1. Check the revision, branch and working tree. Review new files for personal paths, credentials, private office records and platform signing material.
2. Run the [Go checks and platform tests](CONTRIBUTING.md). Build the executable that will be tested. Launch an isolated office and run the checkout exercise. Inspect its original failure, revision, retained test and ZIP.
3. Run the [browser integration test](tests/browser/README.md) and the two-host check. Verify that a model change keeps the work, a restricted client cannot act outside its room and an interrupted turn cannot become a current answer.
4. On supported hardware, check first launch, pairing, revocation, window resizing, dictation and stopping an in-flight reply. Include silent mode, haptics disabled, high contrast and reduced motion. Record unavailable devices explicitly.
5. Rehearse an upgrade with a disposable copy. Verify the rollback path before touching a working office.

## Terminal compatibility

```sh
scripts/release-smoke
scripts/live-release-proof --log-dir .tmp/release-proof
```

The second check starts local services. Use a machine with Redis, Overmind, tmux and netcat. Inspect the transcript and stop any services started manually. For the original release history see the [V1 guide](docs/TERMINAL_V1.md).

## Packages and presentation

- Verify both Apple families, Mac and Linux architectures, Android alignment, minimum OS versions, bundled resources and notices. Compare archive contents with the reviewed revision. Check hashes after extraction.
- Confirm that a clean source checkout offers a working build route. A package link needs both a real download and its digest. Follow the [credits](launch/README.md) to a blank brief with six roles and no inherited work.
- Distinguish a compiled unsigned app from a signed installation and a store submission. Obtain specific approval before signing, changing repository visibility, merging, tagging, hosting, releasing or posting.
- Verify each approved destination independently. Keep the public source, executable distributions and campaign posts separately reviewable.

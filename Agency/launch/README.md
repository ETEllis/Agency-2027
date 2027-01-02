# The agency behind the ad

[Watch the film](https://etellis.github.io/Agency-2027/#watch) · [Meet the team](https://etellis.github.io/Agency-2027/#credits) · [Replay the assignment](https://etellis.github.io/Agency-2027/#record)

A six-role Agency room worked from an existing brief. Its live assignment was “Launch yourself.” The copywriter supplied the credits joke. The producer and fact-checker disagreed on the length of the draft. Both estimates missed. There are 52 whitespace-separated words in [the original](site/copy.md).

The film is a collaboration. Edward Ellis supplied the intent, brief and founder lines. Agency produced campaign direction, copy, a production plan, editing recommendations and a challenge to the claims. Codex checked the work, built the running office, recorded the interfaces and made the final edit. The Observatory projects three original AI-generated sky plates through a procedural lens. A sparse original score follows the cuts. The walkthrough uses Agency’s own control sounds, and the six views have a quieter ambient track. The captions and on-screen writing preserve the story with sound off. The lettering sequence records the founder’s decision to make the icon the initial of the name. It appears at 25 seconds in the master. Separate timed captions are included. No customer or service endorsement is implied.

- [Watch the wide film](site/assets/Agency-hero-wide.mp4) or the [vertical film](site/assets/Agency-hero-vertical.mp4).
- Open the [record of the run](site/replay.json) and [reusable team](site/launch-team.json). The review request is recorded. Release permission stays separate.
- In a running office, open `/?team=launch`. Write a different brief. Review the team, model and access before pressing Go.

## Preview locally

The preview is restricted to a loopback listener. The application starts with a standard brief and one-use sign-in. After signing in, open `http://127.0.0.1:7463/launch/`. The landing page can play the film, select a contributor, replay events and send the team to a blank brief.

```sh
go build -trimpath -o agency .
./agency studio serve --open --site "$PWD/launch/site"
```

The source tree omits executable downloads. **Build from source** stays visible until the preview finds a Mac ZIP and its checksum manifest. To stage a Mac review download, first build the Apple app as described in [the Apple guide](../docs/STUDIO_APPLE.md). With the development directory in `OUTPUT` and the Mac host binary above, run the following on an Apple silicon Mac.

```sh
mkdir -p launch/site/downloads
scripts/package-studio-mac --local-adhoc "$PWD/agency" "$PWD/agency" "$OUTPUT/mac/Agency.app" "$PWD/launch/site/downloads/Agency-Mac.zip"
(cd launch/site/downloads && shasum -a 256 Agency-Mac.zip > SHA256SUMS)
```

Run `node scripts/studio-launch-assets.mjs` after changing the role optics or type. No external dependencies are loaded by the page. Deploying a shared site, signing and making downloads available require separate authorization. Never serve the office data directory. A standalone deployment should use a reviewed release archive and its verified digest.

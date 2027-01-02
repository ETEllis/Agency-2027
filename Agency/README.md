<p align="center">
  <a href="https://github.com/ETEllis/Agency-2027/releases/download/v2.0.0-rc.3/Agency-Android.apk"><b>Download for Android ↓</b></a> &nbsp; · &nbsp;
  <a href="https://etellis.github.io/Agency-2027/desk/"><b>Open in browser ↗</b></a> &nbsp; · &nbsp;
  <a href="https://etellis.github.io/Agency-2027/#watch">Watch the film</a> &nbsp; · &nbsp;
  <a href="https://github.com/ETEllis/Agency-2027/releases/download/v2.0.0-rc.3/SHA256SUMS">Checksums</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/agency-dark.jpg">
  <img src="docs/media/agency-light.jpg" width="100%" alt="Agency — Your intent, multiplied.">
</picture>

<p align="center">
  <a href="https://etellis.github.io/Agency-2027/"><b>Website</b></a> &nbsp; · &nbsp;
  <a href="https://etellis.github.io/Agency-2027/#watch">Watch the film</a> &nbsp; · &nbsp;
  <a href="https://etellis.github.io/Agency-2027/#office">Office tour</a> &nbsp; · &nbsp;
  <a href="#run-agency">Quick start</a> &nbsp; · &nbsp;
  <a href="docs/STUDIO_SETUP.md">Models &amp; voice</a> &nbsp; · &nbsp;
  <a href="docs/README.md">Guides</a>
</p>

**Agency is an open-source office for AI agents.** Speak a brief to the Director, put a pair on a problem, or give the work to a whole team. Follow a decision back to the conversation, the person who made it and the file that changed.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/office-dark.jpg">
  <img src="docs/media/office-light.jpg" width="100%" alt="Agency’s office. A new brief, the handset, five team presets and the Observatory window.">
</picture>

| Pick a starting point | What you’ll see |
| --- | --- |
| [Try the checkout rehearsal](#try-to-buy-a-hat) | Follow a one-dollar mistake from a failing test to the repaired code. No model account required. |
| [Meet the team that made the film](#the-team-behind-the-film) | Follow a credit back to the work, then reuse those six roles for a new brief. |
| [Connect your devices](docs/STUDIO_SETUP.md) | Choose a model, hear a voice and open the same office on another screen. |

## Run Agency

**Already have the app?** [Set up your first office or join one you already use.](docs/STUDIO_SETUP.md)

For the browser and terminal, install [Go 1.24 or later](https://go.dev/dl/) and Git, then run the following from a terminal.

```sh
git clone https://github.com/ETEllis/Agency-2027.git
cd Agency-2027/Agency
go build -trimpath -o agency .
./agency studio serve --open --site "$PWD/launch/site"
```

Keep that terminal open. Your browser signs in with a one-use link. The office listens on this computer and saves work in `~/.agency/studio`. Keep that directory private.

**Building a native app?** [Mac, iPhone and iPad](docs/STUDIO_APPLE.md) · [Android](docs/STUDIO_ANDROID.md) · [Release checks](docs/STUDIO_RELEASE.md)

### Try to buy a hat

Choose **Set up later** on the first screen, then **Try the checkout rehearsal** and **Go**. Two discounts apply to one hat. Only the better one should count.

The hat should cost **$8**. The customer paid **$7**. When progress slips from 34% to 27%, move the **Together** scrubber to the failed test. The team map and timeline meet at the same exchange. Open **Evidence** for the failure and **Output** for the repair and its regression test.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/media/checkout-dark.png">
  <img src="docs/media/checkout-light.png" width="100%" alt="Checkout rehearsal at event eight. Tester reports that the shopper paid 700 cents instead of 800. Progress returns to 27 percent.">
</picture>

This is a controlled exercise. The stages are scripted, the host runs the Go checks, and no money changes hands. On a narrow screen, switch between **Team** and **Time** to inspect the same event.

## Give the office a real assignment

**Switch agents. Keep the work, decisions, permissions, and momentum.**

Setup looks for existing connections, installed models and available voices. Pick a model and test it before making it your default. You can give the Director, a specialist and a reviewer different models. Agency starts in local-only mode. Tests on a hosted service may use credits or plan allowance.

Open a second terminal in the same directory to work with the same office.

```sh
./agency studio run --team launch 'Invite independent bookshops to an after-hours reading.'
./agency studio tui
```

Press **i** to write, **Tab** to change views and **?** for commands. Enter `/setup` to return to guided setup. The original coding terminal remains available as `./agency`.

### The team behind the film

> Launch yourself.

A six-role team already had the campaign brief. That line started the run. The producer and fact-checker disagreed about how many words were in the draft. Both missed. [Count them yourself.](launch/site/copy.md)

Open the [interactive credits](https://etellis.github.io/Agency-2027/#credits), pick a contributor and choose **Find this moment**. Move through all 29 recorded events. With your own office running, select **Use this team** to start a blank brief. The six roles come with you. Their conversations, files and approvals stay behind.

[Meet the contributors](launch/README.md) · [Read the redacted record](launch/site/replay.json) · [Inspect the team](launch/site/launch-team.json)

## Make it yours

| If you want to… | Start here |
| --- | --- |
| Speak to the Director and interrupt a reply | [Voice and privacy](docs/STUDIO_VOICE.md) |
| Use a phone, tablet or Mac | [iPhone, iPad and Mac](docs/STUDIO_APPLE.md) · [Android](docs/STUDIO_ANDROID.md) |
| Work on a codebase | [Coding pair and isolated checks](docs/STUDIO_CODE.md) |
| Keep working across computers | [Handoff and recovery](docs/STUDIO_SYNC.md) · [Hosting](docs/STUDIO_HOSTING.md) |
| See when a smaller team wins | [The comparison](docs/STUDIO_EXPERIMENT.md) |

The twelve presets are starting points. Open **Teams** to change the roles, routes and checks. Each assignment keeps a copy of the team that ran it. Review the [permissions and operational limits](docs/STUDIO_OPERATIONS.md) before connecting a provider or sharing a room.

[Documentation](docs/README.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Design](BRAND.md) · [Agency Classic](https://github.com/ETEllis/Agency-Classic)

Agency builds on OpenCode and TeamCode and retains the Go module `github.com/ETEllis/teamcode`. The code is available under the [MIT license](LICENSE). See the [original attribution](NOTICE.md) and [third-party notices](THIRD_PARTY_NOTICES.txt).

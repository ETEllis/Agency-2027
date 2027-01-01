<p align="center">
  <a href="https://etellis.github.io/Agency/"><strong>Visit Agency</strong></a> &nbsp; · &nbsp;
  <a href="https://etellis.github.io/Agency/#watch">Watch the film · 52s</a> &nbsp; · &nbsp;
  <a href="#run-agency">Get started</a> &nbsp; · &nbsp;
  <a href="Agency/docs/README.md">Guides</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Agency/docs/media/agency-dark.jpg">
  <img src="Agency/docs/media/agency-light.jpg" width="100%" alt="Agency — Your intent, multiplied.">
</picture>

**Take your office with you.** Tell your AI team what you need. Watch the work change hands, step in when it matters and pick it back up on another device.

[Tour the office](https://etellis.github.io/Agency/#office) · [See how the team made the film](https://etellis.github.io/Agency/#record) · [Download the source](https://github.com/ETEllis/Agency-2027/archive/refs/heads/main.zip)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Agency/docs/media/office-dark.jpg">
  <img src="Agency/docs/media/office-light.jpg" width="100%" alt="A blank brief with a handset and five teams beside the Observatory window.">
</picture>

## On the ferry home

You have a camera full of footage, two sets of notes and an hour before you dock. Give the **Launch** team a brief like this, then paste in your notes.

> We went for the beaches. The best scene was breakfast with the baker. Open there. Give us a five-scene episode outline, a one-page island guide and a list of shots we still need. Flag any price, sailing or name we need to check. Leave gaps where the notes run out.

Follow the handoffs in **Team**, rewind a decision in **Time** and open the draft in **Output**. You decide what goes out.

## Run Agency

[Web and terminal](Agency/docs/STUDIO_OPERATIONS.md) · [Mac, iPhone and iPad](Agency/docs/STUDIO_APPLE.md#reproduce-a-build) · [Android](Agency/docs/STUDIO_ANDROID.md#build-and-verify)

This release candidate is available as source. With Git and [Go 1.24 or later](https://go.dev/dl/) installed, open a terminal and run

```sh
git clone https://github.com/ETEllis/Agency-2027.git
cd Agency-2027/Agency
go run . studio serve --open --team launch --site "$PWD/launch/site"
```

Keep the terminal open while you work. [Choose a model and voice](Agency/docs/STUDIO_SETUP.md) for a real brief. To explore without a model account, choose **Set up later**, **Try the checkout rehearsal** and **Go**.

[Source](Agency/) · [Build checks](Agency/docs/STUDIO_RELEASE.md) · [Security](Agency/SECURITY.md) · [MIT license](LICENSE) · [Credits](Agency/NOTICE.md) · [Third-party notices](Agency/THIRD_PARTY_NOTICES.txt)

The [original project history](https://github.com/ETEllis/Agency/tree/0e2f22c55bf2df0caa048f461fc39341c4c32702) remains available. Run project commands inside the `Agency` folder.

<p align="center">
  <a href="https://etellis.github.io/Agency-2027/"><b>Agency</b></a> &nbsp; · &nbsp;
  <a href="https://etellis.github.io/Agency-2027/#field-notes">Try Field Notes</a> &nbsp; · &nbsp;
  <a href="https://etellis.github.io/Agency-2027/demo/">Product demo</a> &nbsp; · &nbsp;
  <a href="#run-agency">Get started</a> &nbsp; · &nbsp;
  <a href="Agency/docs/README.md">Docs</a>
</p>

[![Agency. The office you take with you. Play the 52-second film over a night view of Seoul.](Agency/docs/media/Seoul-cover.jpg)](https://etellis.github.io/Agency-2027/#watch)

<h2 align="center">Your intent, multiplied.</h2>

<p align="center">An open-source AI office for people who work on the move.<br>Speak a brief, put a team on it and pick up the work on another device.</p>

<p align="center">
  <a href="#on-the-ferry-home">Field Notes</a> &nbsp; / &nbsp;
  <a href="#inside-the-office">The desk</a> &nbsp; / &nbsp;
  <a href="#rewind-the-work">Team &amp; Time</a> &nbsp; / &nbsp;
  <a href="#the-team-behind-the-film">The launch</a>
</p>

## On the ferry home

You went for the beaches. The best scene was breakfast with the baker. The camera’s full, the ferry’s moving and you have an hour to figure out the episode.

[![Move a notebook across the ferry deck, change the format and switch to the Seoul skyline. Open the interactive example.](Agency/docs/media/notes.gif)](https://etellis.github.io/Agency-2027/#field-notes)

**[Try it in your browser ↗](https://etellis.github.io/Agency-2027/#field-notes)** &nbsp; Drag the card across the scene. Edit the notes, choose an episode outline, travel guide or sponsor update, then copy the brief. The example runs in your tab. Nothing goes to a model.

**[On iPad](Agency/docs/STUDIO_APPLE.md#take-the-desk-with-you)**, drag the desk by its surface or the blank page. Tap the picture between the phone and **Go** for seven views, or open the notebook to plan the shots you still need.

## Inside the office

Give the Director a call or type while the ferry’s loud. Choose a pair for a second opinion or bring in the Launch team. Change your mind about the team and keep the draft.

[![A recorded Agency session changing teams and entering a new brief beside the moving Observatory. Play the complete demo.](Agency/docs/media/office.gif)](https://etellis.github.io/Agency-2027/demo/)

[**Play the full walkthrough · 0:39**](https://etellis.github.io/Agency-2027/demo/) &nbsp; · &nbsp; [Set up voice](Agency/docs/STUDIO_VOICE.md) &nbsp; · &nbsp; [Link a device](Agency/docs/STUDIO_SETUP.md)

### Change the view. Keep the brief.

[![Six views from the Apple app. Seoul, Anafi, Kyoto, Bernina, Wadi Rum and Coast. Play the scene reel.](Agency/docs/media/locations.jpg)](https://etellis.github.io/Agency-2027/demo/#views)

[**See the views in motion · 0:24**](https://etellis.github.io/Agency-2027/demo/#views) &nbsp; The river catches headlights in Seoul. Spray clears the rail on the Anafi ferry. For a little more distance from work, there’s always the Observatory.

## Rewind the work

One hat. Two discounts. The shopper pays $7 instead of $8. Progress drops from 34% to 27%. Drag the timeline back and the team map shows who caught it.

[![Ten pairs exchanging work alongside the synchronized timeline. Open the chaptered demo.](Agency/docs/media/handoffs.gif)](https://etellis.github.io/Agency-2027/demo/)

The checkout rehearsal uses scripted stages and real Go checks. You can inspect the failure, the repair and the test that stays behind. No payment or model account needed.

## The team behind the film

Six roles. One assignment. **Launch yourself.** Open a credit and follow the work back to its source.

[![The six-role launch team’s recorded timeline plays through to review. Open the interactive replay.](Agency/docs/media/replay.gif)](https://etellis.github.io/Agency-2027/#record)

The producer counted 62 words. The fact-checker got 53. Both missed.

[![The two word counts are crossed out and the original count of 52 appears. Read the script.](Agency/docs/media/evidence.gif)](Agency/launch/site/copy.md)

[**Watch the film**](https://etellis.github.io/Agency-2027/#watch) &nbsp; · &nbsp; [Meet the six roles](https://etellis.github.io/Agency-2027/#credits) &nbsp; · &nbsp; [Scrub all 29 events](https://etellis.github.io/Agency-2027/#record) &nbsp; · &nbsp; [Use this team](https://etellis.github.io/Agency-2027/#get)

## Run Agency

[**Download source ↓**](https://github.com/ETEllis/Agency-2027/archive/refs/heads/main.zip) &nbsp; · &nbsp; [Web and terminal](Agency/docs/STUDIO_OPERATIONS.md) &nbsp; · &nbsp; [Mac, iPhone and iPad](Agency/docs/STUDIO_APPLE.md#reproduce-a-build) &nbsp; · &nbsp; [Android](Agency/docs/STUDIO_ANDROID.md#build-and-verify)

This release candidate is available as source. To open the web app with the six launch roles, install Git and [Go 1.24 or later](https://go.dev/dl/), then run

```sh
git clone https://github.com/ETEllis/Agency-2027.git
cd Agency-2027/Agency
go run . studio serve --open --team launch --site "$PWD/launch/site"
```

Keep the terminal open. [Choose a model and voice](Agency/docs/STUDIO_SETUP.md) for a real brief. To try the rehearsal, choose **Set up later**, **Try the checkout rehearsal** and **Go**.

<details>
<summary><strong>For builders · clients, hosting, permissions and project history</strong></summary>

Run project commands inside the <code>Agency</code> folder. The office holds the journal, each device has its own access and each run keeps a copy of the team that did the work.

[Architecture](Agency/HANDOFF.md) · [Hosting](Agency/docs/STUDIO_HOSTING.md) · [Handoffs](Agency/docs/STUDIO_SYNC.md) · [Permissions](Agency/docs/STUDIO_OPERATIONS.md) · [Build checks](Agency/docs/STUDIO_RELEASE.md) · [Contribute](Agency/CONTRIBUTING.md) · [Original project history](https://github.com/ETEllis/Agency/tree/0e2f22c55bf2df0caa048f461fc39341c4c32702)

</details>

---

<p align="center"><a href="https://etellis.github.io/Agency-2027/">Website</a> &nbsp; · &nbsp; <a href="Agency/SECURITY.md">Security</a> &nbsp; · &nbsp; <a href="LICENSE">MIT license</a> &nbsp; · &nbsp; <a href="Agency/NOTICE.md">Credits</a> &nbsp; · &nbsp; <a href="Agency/THIRD_PARTY_NOTICES.txt">Third-party notices</a></p>

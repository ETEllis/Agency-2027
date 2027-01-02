# Agency on Android

## Get the app

The [Agency Android installer](https://github.com/ETEllis/Agency-2027/releases/download/v2.0.0-rc.3/Agency-Android.apk) is the download for version 2.0.0-rc.3. This candidate is debug-signed so it can be installed for review. It is not a Play Store or production-keystore release. Confirm the source and file on the [release page](https://github.com/ETEllis/Agency-2027/releases/tag/v2.0.0-rc.3) before opening the download on a supported 64-bit Android device running Android 10 or later. Review Android’s install prompt and open **Agency**. The full app includes its own office and model engine. Model files download separately.

Choosing **Use this team** on the campaign page opens Agency with the Launch team when the app is already installed. If Android asks you to install first, download the APK, open Agency, then return to the same page and choose **Use this team** again. The chosen team stays selected through first-run setup.

## Start on this device

1. Wait for **Set up Agency** to check what is ready. Choose **Start with this model** if one is available. Otherwise check the size and tap **Download & start**. To select a different download, tap **Choose another local model**. See [model sizes and uses](STUDIO_SETUP.md#choose-a-download).
2. Leave Agency open. You can **Pause download**, then choose **Resume download**. After an interruption, use **Check download** or **Retry download**. Wait for the local check to finish.
3. Choose **Director**, type a short request and tap **Go**. With a hardware keyboard, use **Ctrl+Enter**. Read the answer, use **Copy** or **Share** if you wish, and expand the details to see **Team** and **Time**.
4. To reuse a result, choose **Keep doing this**. Try **Only when I ask** first. [Review automatic runs](STUDIO_OPERATIONS.md#keep-doing-this) before enabling them. Android can suspend the office when the app is in the background.

A text request works without a voice. **Browse voices** lets you choose an offline Android voice. Setup checks available voices and dictation support without recording. If there’s no suitable voice, you can keep typing, use **Install Android voices** where available, or choose the larger Liquid Omni download for English speech. Switching models can pause work already using the old download.

## Use an account or another office

- Open **Models and providers** to choose an account or provider. For [ChatGPT or an API key](STUDIO_SETUP.md#connect-an-account), approve online access only when you want it. Select **Refuseless** before pasting an `abl_` key. Review the returned models, reasoning options and any charge for a test. Use **Scan again** after changing a connection.
- To use existing work, open **Advanced → Paste device link** or **Keep working while I’m away → Connect an existing office**. Check the destination and approve the switch. Save your draft first. The linked office keeps its own models, work and permissions. Remembered credentials use Android Keystore protection.
- To invite your own second device, open **Settings → Devices and access → Link my device**. Share the one-use link privately. A private link carries the certificate fingerprint. A public HTTPS invitation uses the system certificate checks and asks you to confirm the named host.
- Open **Contact desk** as the owner to [practice a reply](STUDIO_CONTACT.md). **Keep working while I’m away** also lets you [prepare another host](STUDIO_HOSTING.md) without buying a server.

## Field notes

Using your on-device office, make Qwen3.5 0.8B or Liquid LFM3 Omni 2B the active default. Tap the field note button and choose **Describe a photo**. With Omni you can also choose **Transcribe a WAV**. Select one file with Android’s picker. Edit the observation and tap **Add to brief** to append it to your existing draft. Review the draft before pressing **Go**.

Use a JPEG or PNG, or a 16-bit PCM WAV up to 30 seconds. The file limit is 5 MiB. Android resizes large photos for local analysis. If you switch offices or models, choose the file again. See [supported formats](STUDIO_OPERATIONS.md#add-a-photo-or-recording).

## Calling and feedback

Tap the handset for a local conversation. Its rim unfolds into a suspended Möbius ribbon. Tap the ribbon or use Back to end the call and return to the panel. A long press, the accessibility action or Shift+F10 opens the transcript and settings without starting the microphone. Direct automatic turns require a ready local path and an empty draft. Hosted routes require confirmation.

Sounds and haptics are independent settings. The app uses system touch feedback and short, preloaded sonification samples. Preview them on a device to check the physical feel. An existing system mute, touch setting or notification-channel preference still applies. A live call takes precedence over interface noises.

The first call may request microphone permission. If Android’s offline recognizer is unavailable, an active Liquid Omni model on this device can transcribe short English turns locally. That fallback is limited to the embedded office. A paired office has its own capabilities. Cancel the call or return to typing if recognition is unavailable.

## Layout and interaction

The office uses [Material 3 Expressive principles](https://design.google/library/expressive-material-design-google-research) in native framework controls. One editor contains the profile selector, a dimensional sea-glass voice key and a copper action. The office wall extends behind the system bars, while [insets](https://developer.android.com/develop/ui/views/layout/edge-to-edge) protect the controls, keyboard and camera cutouts.

**Settings → Window** defaults to Observatory. The glass and rim stay fixed. The view banks across three overlapping panoramas. Near stars move faster than the distant sky. The most recently updated running job gradually changes flight speed. A waiting job coasts. Tap the porthole to pause or resume the orbit. The lens uses an Android [bitmap mesh](https://developer.android.com/reference/android/graphics/Canvas#drawBitmapMesh(android.graphics.Bitmap,int,int,float%5B%5D,int,int%5B%5D,int,android.graphics.Paint)) to compress the view toward the edge. Use the event ledger to check progress or diagnose an interruption. The window holds still when hidden, in [Battery Saver](https://developer.android.com/reference/android/os/PowerManager#isPowerSaveMode()) or when [system animations are disabled](https://developer.android.com/reference/android/animation/ValueAnimator#areAnimatorsEnabled()). Choose Coast for the Mediterranean window, with separate day, night, portrait and landscape artwork.

Select System, Light or Dark on this device. In **Settings → Appearance**, select Limestone for fine paper grain, Crystal for luminous edges, Sea glass for a soft tint or Titanium for a horizontal brushed texture. The finish and window are independent choices stored only on this device. Both carry across day and night appearances. These finishes use lightweight Canvas gradients and texture tiles. The same controls, permissions and work history remain available with every finish.

The Agency Signature typeface includes the original curved initial and the five following letters in one accessible wordmark. It is adapted from Instrument Sans. See **Settings → About** for the [SIL Open Font License 1.1](../brand/OFL.txt). The launcher and notification graphics use the same initial in monochrome. Android may apply system colors to themed icons.

The [window size classes](https://developer.android.com/develop/ui/views/layout/use-window-size-classes) drive [adaptive navigation](https://developer.android.com/develop/ui/views/layout/build-responsive-navigation).

| Available width | Navigation and work |
| --- | --- |
| Under 600 dp | Bottom destinations. Six team controls fit across the console at normal text size and wrap onto additional rows at large sizes. The keyboard leaves the editor and actions reachable. |
| 600 to 839 dp | Leading rail with a scrollable working column. |
| 840 dp or more | Leading rail and paired panes for the office, assignment, team, room and settings views. Wide layouts keep a reading-width limit. |

The client registers [predictive back](https://developer.android.com/guide/navigation/custom-back/predictive-back-gesture) only within the navigation history and secondary destinations. Android 14 and newer can preview progress and cancel the transition. Android retains the root back-to-home gesture. Controls use platform [haptic feedback](https://developer.android.com/develop/ui/views/haptics/haptic-feedback) and respect the user's animator setting for motion effects.

The Apache-2.0 AndroidLiquidGlass / Backdrop reference illustrates the response of a lens to touch. Agency draws its own layered highlights, curved seams and pressed states. No Compose or third-party glass runtime is included.

### Follow the work

- **Team** shows the selected run's roles and actual routes. The two optical halves distinguish the partners. The selected event highlights its participants and direction. Pinch to zoom and drag while enlarged. Choose a role or use **People and permissions** to see ownership, tools and evidence.
- **Time** places events in chronological order with extra spacing for simultaneous work. Thicker marks indicate senders, crossings connect participants, rings denote checks and crosses identify failures or returns. Drag across the lanes at normal zoom, use the slider or select an entry in the ledger. The same selection drives replay, comparison, evidence inspection and branching.
- **Keyboard and TalkBack** have text alternatives to the canvas. Use left and right to move through a focused trace, Enter to select, plus and minus to zoom, and zero to reset. The role picker and event ledger expose names and actions without relying on color.
- **Rooms** supports invitations, direct delegation and inspection of the text crossing a handoff. Owners control access and scheduling. The client checks each artifact's size and SHA-256 before offering to save it. The mobile preview limit is 16 MiB.
- **Director** supports device dictation with a compatible on-device speech recognizer on Android 12 and later. See [local speech options](STUDIO_VOICE.md#start-locally) if recognition is unavailable. Choose device or host playback, separate the spoken and review models, interrupt an answer or revise an assignment. The app asks before turning a conversation into work. Hosted generation can incur charges. Decision notifications reflect foreground updates while connected. Background push delivery is outside this client.

## Connect manually

1. On the host, start Studio with HTTPS on its reachable address. A private certificate can be generated with `--pin`. Compare its SHA-256 fingerprint with the host owner over a separate trusted channel.
2. In Settings on an owner client, open Devices. Issue a token restricted to the required rooms. An owner token also grants approvals, model settings and device management.
3. On Android, enter the exact HTTPS origin, device token and optional certificate fingerprint. Leave **Remember on this device** selected to store the pairing encrypted with an Android Keystore key.
4. A direct local connection on Android 17 can show the system **Nearby devices** prompt. Review the displayed host before granting permission. Studio does not scan for other machines.
5. Pick a team and a model. If the device has restricted access, choose an available room. Type the desired result and press **Go** or use **Ctrl+Enter**. The handset starts a conversation with the Director. Review any hosted provider or spending prompt before proceeding.

For a USB-only development connection, an authorized ADB reverse can expose the host on device loopback. Use `http://127.0.0.1:7463` in that case. Remote origins require HTTPS. The client refuses redirects. Keep long-lived credentials out of URLs.

## Local network access

[Android 17](https://developer.android.com/about/versions/17/behavior-changes-17) enforces the [local network permission](https://developer.android.com/privacy-and-security/local-network-permission) for apps targeting API 37. This client connects to a known, manually supplied origin. It declares `android.permission.ACCESS_LOCAL_NETWORK` and checks it at runtime on API 37 and later for direct LAN hosts.

The local-host check recognizes private and link-local IP addresses, IPv6 unique-local addresses, single-label hostnames and common LAN suffixes. It checks ordinary DNS results on the I/O executor for split-DNS configurations. A `.local` name is classified before resolving it. Public addresses and numeric loopback do not require a LAN prompt. A network that changes how a hostname resolves can require a fresh connection. Android enforces the final network boundary.

If permission is denied, choose **Allow local access** or **App permissions** when ready. A saved office retries only after permission is granted. For a connected LAN office, revocation stops foreground refresh and voice access. Android can restart an app after revoking a permission. Existing host work continues independently. Reopening checks the authorized snapshot. Unconfirmed mutations are never automatically resubmitted. Disconnecting clears the local pairing. Revoking the device on the host invalidates its token.

## Build and verify

| Component | Setting |
| --- | --- |
| Compile platform | Android SDK 37.2 |
| Target platform | Android 17, API 37 |
| Minimum platform | Android 10, API 29 |
| Toolchain | JDK 17 for assembly. Gradle uses Java 17 source compatibility. The standalone SDK script uses Java 8 syntax. The API 37 framework tests require JDK 21 or newer. |
| Build Tools | 37.0.0 |
| Gradle and Android Gradle Plugin | 9.6.0 and 9.5.3 |

For the embedded office, install Go 1.24 or later, CMake, Ninja and Android NDK 29. The build fetches and checks a pinned llama.cpp archive. Set `ANDROID_NDK_HOME` to the NDK folder and `OUTPUT` to an absolute external build directory. Use `AGENCY_ENGINE_DIR` outside the library tree to reuse the engine. Build both 64-bit libraries from the folder containing `go.mod`. Gradle uses AGENCY_ANDROID_OFFICE to package them. Without the libraries, the Android client requires a separate office.

    export AGENCY_ENGINE_DIR="$OUTPUT/engine"
    export AGENCY_ANDROID_OFFICE="$OUTPUT/libs"
    scripts/build-mobile-office android "$AGENCY_ANDROID_OFFICE" arm64
    scripts/build-mobile-office android "$AGENCY_ANDROID_OFFICE" amd64

Set `JAVA_HOME`, `ANDROID_HOME` and `OUTPUT` to the JDK, SDK and output directory. The direct SDK workflow uses AAPT2, javac, D8 and zipalign. The Gradle workflow uses the included Android project.

```sh
cd clients/android
export PATH="$JAVA_HOME/bin:$PATH"
scripts/check-sdk "$OUTPUT"
scripts/build-sdk "$OUTPUT"
gradle :app:assembleRelease
```

The direct build produces `Agency-unsigned.apk` for inspection and builds both embedded libraries if `AGENCY_ANDROID_OFFICE` is unset. Keep the same variable set for Gradle to package those libraries. The package ID is `xyz.etellis.agency.studio`, version code 3. Neither path embeds a signing key. An approved signature is required before installation. For a signed APK and an authorized device, the helper verifies the signature, alignment, package name and selected device before installation and launch.

```sh
scripts/install-signed "$DEVICE_SERIAL" "$SIGNED_APK"
```

The portable checks exercise origin restrictions, credentials and file identifiers on the host JVM. To add a read-only check against an authorized server, set `AGENCY_TEST_ORIGIN`, `AGENCY_TEST_TOKEN_FILE` and, for private HTTPS, `AGENCY_TEST_PIN`. Run `scripts/check-sdk "$OUTPUT"` again. The checks read the office state and voice capabilities. Check the exact signed release artifact separately. The package and device checks do not establish that its signer is trusted.

Before distribution, check pause and resume, backgrounding, Battery Saver, reduced motion, both windows with all four finishes, and permission grant, denial, revocation and saved reconnect on API 37. Verify a phone in portrait and landscape, a tablet in split screen, light and dark appearances, larger fonts, a hardware keyboard, TalkBack, predictive back cancellation, dictation, interruption and the approval flow. Host-side probes cannot establish device behavior.

## Platform references

The project follows the [Android 17 SDK setup](https://developer.android.com/about/versions/17/setup-sdk), [Android 17 behavior changes](https://developer.android.com/about/versions/17/behavior-changes-17) and [edge-to-edge guidance for Views](https://developer.android.com/develop/ui/views/layout/edge-to-edge). The [Android Gradle plugin release notes](https://developer.android.com/build/releases/gradle-plugin) describe the compatible toolchain. When changing SDK versions, exercise both the granted and refused local network paths.

## Run the interface tests

Run `gradle :app:testDebugUnitTest` on JDK 21 or newer. The tests use [Robolectric](https://robolectric.org/getting-started/) 4.18.1 at API 37 with native graphics. They do not require a signing key, an emulator or an installed phone. They exercise start and resume, voice selection, recording with synthetic audio, hosted consent, Field Notes, Contact Desk, repeat permissions, adaptive layouts and answer details. The test transport disables service requests.

The default fixture uses anonymous test data. For a replay from an isolated test office, set `AGENCY_ANDROID_TEST_STATE` to a protocol 1 state snapshot containing a completed checkout. Never use a personal office dump for a shared build. Set `AGENCY_ANDROID_SHOTS` to an empty, private folder to export the layouts. Use `ROBOLECTRIC_DEPENDENCY_DIR` for a local directory containing the matching instrumented framework when testing offline. The screenshots establish rendering and interaction in a test framework. Permissions, input devices, notification delivery and real device timing still need a phone.

An emulator run separately showed a Qwen3.5 0.8B download, a completed Director answer and a reopened office. The newer interface tests used synthetic responses and blocked real network calls. Neither check establishes release signing, physical microphone quality, a live provider account or a public deployment.

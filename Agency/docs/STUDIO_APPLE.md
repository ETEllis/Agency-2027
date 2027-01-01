# Agency for Mac, iPhone and iPad

The Apple app connects to the Studio office on the selected host. A native Mac target and a universal iPhone and iPad target share the same routing and room permissions. Each window owns its draft and its place in the run. The Mac also has a separate local IPC window for the original office.

## First launch

[Set up the office](STUDIO_SETUP.md) on any device. The packaged Mac app starts an authenticated, loopback-only process. The mobile build runs the office inside the app and stores its provider credentials under a Keychain-protected key. The office on your first device remains authoritative when you use a one-use invitation on another device.

## Take the desk with you

On iPad, put one finger on the desk surface or the blank page and drag. Tap the page to write. Once you’re editing, dragging in the text selects it. Double-tap the casing to return the desk to its starting position. When the keyboard or a smaller window leaves less room, swipe vertically to scroll and drag sideways to move the desk. Its position adjusts when you rotate or close the keyboard.

The picture button between the phone and **Go** lets you switch views, pause scenery or reset the desk. VoiceOver users can move the desk in each direction with the button’s actions. **Settings → Office finish → View** also works on iPhone, iPad and Mac. Observatory looks into space through the original lens. Coast looks through a plaster arch. Seoul at night opens directly over the Han River. The Anafi ferry, Bernina Express, Kyoto garden and Wadi Rum each have their own perspective and moving details. The scenery is illustrative. Check the ledger for job status.

The five new location images are original AI-generated interpretations. Metal projects the artwork onto a depth mesh with a virtual camera. Reduce Motion and Low Power Mode stop the camera and ambient effects.

Tap the notebook beside Refresh for **Field Notes**. Choose an episode outline, shot list, written guide or sponsor update. Review the suggested team and make an editable brief. If you already have a brief, you can add to it or replace it. Nothing is sent until you press **Go**. Notes live in memory for the current office, room and window. Save important notes elsewhere before switching rooms or closing the app.

The mobile app provides **Open Field Notes** and **Choose Office View** in Apple Shortcuts. Neither action sends a brief or starts a call. A local handset call uses an available, unmetered local model. If the current route needs confirmation, **Use local for this call** switches just that conversation. Tap the phone to begin.

## Reproduce a build

Use Xcode 27 or later with matching SDKs. Both shared schemes and the Swift package require macOS 27 or iOS and iPadOS 27. The app uses native glass controls, adaptive tabs, system typography, toolbar visibility priorities and a paired day and night backdrop. There are no external Swift dependencies.

Create a writable build directory with enough disk space and set OUTPUT to its absolute path. From the repository root, run the two commands independently.

```sh
cd desktop/Agency
Scripts/build-apple "$OUTPUT" mac
Scripts/build-apple "$OUTPUT" mobile
```

The mobile script requires Go with cgo and the iPhoneOS SDK. It builds a static library from clients/embedded unless AGENCY_MOBILE_LIB_DIR points to an existing build. The device project can also run as a remote client without that library. For a locally signed Mac development package, first build the command-line executable as described in [release checks](STUDIO_RELEASE.md). Then run the following from the repository root with explicit local signing authority.

    scripts/package-studio-mac --local-adhoc ./agency ./agency "$OUTPUT/mac/Agency.app" "$OUTPUT/Agency-Mac.zip"

The packaging step seals the bundle, checks its helper, verifies the unpacked archive and rejects a linker-only signature. It does not notarize or distribute software.

The script directs derived data and object caches to the selected volume and disables Xcode signing. The device build contains both iPhone and iPad families. It requires a valid approved development profile and signature before installation. For a simulator build, run the same command with simulator on a Mac where the matching runtime is already present.

If you add Swift source files, regenerate Agency.xcodeproj with XcodeGen from project.yml. Run Scripts/wire.py when the Go Studio types change. The original Agency initial in Artwork/Mark.svg is also the first letter of the Agency Signature wordmark. The custom font and its SIL Open Font License are bundled together. Registration is private to this app process. Scripts/icons.sh uses librsvg to rebuild the checked-in icon catalogs. Xcode does not need either generator for a normal build.

## Build on a constrained host

The normal Xcode build compiles the app icons from the checked-in catalog. If the asset compiler cannot create its temporary directory, an inspector can build an arm64 development candidate directly from current Swift source using the same SDK. This requires an existing, trusted Agency icon compilation from the matching catalog. Set ICONS to its resource directory, HASHES to a reviewed JSON manifest with mac and mobile keys, each mapping the expected icon filenames to SHA-256 digests. The Mac set contains AppIcon.icns. The device set contains AppIcon60x60@2x.png and AppIcon76x76@2x~ipad.png. Include Assets.car in each manifest only if the compiled catalog matches those same icons. Without the catalog, the script embeds verified standalone files, omits CFBundleIconName and declares the icon filenames directly. Standalone inspection bundles must never mix a new icon with an older catalog.

    python3 -B Scripts/build-direct-apple "$OUTPUT" mac "$MAC_ICONS" "$HASHES"
    python3 -B Scripts/build-direct-apple "$OUTPUT" mobile "$IOS_ICONS" "$HASHES"

Each target needs an unused output subdirectory. The builder validates the catalog digests, compiles all app source against SDK 27, writes fresh bundle metadata and copies only those icon files and the five backgrounds, Agency Signature font and its license. A standalone-icon build is only for local inspection. iOS distribution requires the complete Xcode build, current icon catalog, signing and distribution approval. The adjacent direct-build.json records sources, platform and file digests. No prebuilt executable, developer identity, key or profile is imported. This is an inspection build. Use the Xcode path and the approved development profile for device installation.

## The native work surface

Choose System, Light or Dark in Settings. The choice applies to the office and the instruments in a run. In Settings, choose your view independently of the console finish. The Mac host menu offers the same controls. Observatory is the default. Tap or click the round window to pause the orbit, then tap again to resume from the same point. Its glass stays fixed. The view banks and pitches across three overlapping sky sectors. Forward speed eases toward the progress of the most recently updated running job, then coasts when a job waits for you. The ledger remains the source of truth. Reduce Motion, Low Power Mode and inactive scenes suspend updates. The window sits above the writing surface in portrait. Coast uses matching day, night, landscape and portrait artwork.

Choose Limestone, Crystal, Sea glass or Titanium under Settings to adjust the console on this device. Limestone is the default. Reduce Transparency keeps the console opaque and Increase Contrast suppresses texture. Neither preference changes routing or the office’s state. Narrow windows and portrait devices use dedicated vertical artwork. On Mac, the toolbar keeps destinations available as the window resizes. On iPad, the native adaptable tab bar supports the sidebar and multiple windows. In the office, use the team shelf to change who receives the brief. The information button shows the selected permissions. The handset starts a Director call when the local speech and model routes are ready. Hold it to open the transcript and controls. The circular arrow refreshes the host snapshot and Go starts the assignment. A blank brief focuses the editor. Choosing the checkout example fills an editable draft without starting a run.

On a wide display the role map and timeline share one event cursor. At smaller widths, Team and Time switch views without resetting it. The paired medallions brighten their participating half at an exchange. A single glint runs along the selected route when an event changes. No animation implies work between receipts. Reduce Motion suppresses the glint, tilt and selection travel.

## Phone, tablet and folding displays

- On a compact phone the Director is reachable from the tab bar. The call key unfolds into a silk ribbon that responds to speech. Tap the ribbon to stop capture and bring the controls back. A permission problem or a route requiring approval opens the full panel.
- On iPad, work in a resizable window or open an assignment alongside another window. With a hardware keyboard, use the Agency commands for writing a brief, opening the Director and refreshing. The scene keeps its draft, selected role and event when the window narrows.
- On iPhone Duo, the same iOS target reflows from one instrument to a stacked or linked layout as the window changes. The code uses available space and Dynamic Type. An active division reported by the system splits the office into a writing surface and a window. During a run, the second pane holds the timeline and transport. A tabletop fold keeps the writing area below the hinge.

The Xcode project enables the reserved-region query when built against iOS SDK 27.1 or later and gates it at runtime. SDK 27.0 builds use the resizable layout and system safe areas. For the distinction and simulator steps, see [Apple’s iPhone Duo preparation guide](https://developer.apple.com/iphone-duo/prepare/) and [adaptive layouts](https://developer.apple.com/videos/play/tech-talks/111463/). Test a folded call, unfold during a draft, scrub while partly folded and rotate during playback. Geometry tests cover window sizes and reserved rectangles. They cannot verify a physical hinge or the 27.1 system bars.

**Feedback** has independent controls for local sound and haptics. Preview a cue in Settings. Playback yields to the Director and the system. Mac haptics depend on a supported trackpad. Physical feedback on iPhone and iPad depends on the available hardware and system settings. Text and selection states work with both turned off.

## Connect manually to a separate office

1. On the host, start the server with agency studio serve. Keep the private credentials file outside the source tree. On a Mac running the host, use its loopback address and the local owner token. Otherwise, issue a separate device token in Settings under Devices. Restrict it to the required rooms unless this device needs full owner controls.
2. For a remote connection, use a trusted HTTPS origin or the server’s private certificate option. Bind the server to the actual host address used by the client. Verify the SHA-256 fingerprint of the DER leaf on the host through a separate channel. The app checks the exact origin, server name and certificate. Redirects are refused.
3. Enter the origin, token and optional fingerprint in the app. Memory-only pairing is available. Remembering a pairing stores its credentials in the device Keychain. A hosted provider secret belongs on the selected host. It is never part of the device token, timeline or deep link.
4. Open Settings to inspect the host, policy, schedules and profiles. Test a configured profile before assigning a team. Enabling hosted profiles can incur provider charges. The app never provisions a cloud account during onboarding.
5. Disconnecting removes the saved local pairing. Revoke the access token from an owner client to deny future requests.

A Mac can also launch with AGENCY_STUDIO_URL, AGENCY_STUDIO_TOKEN and optionally AGENCY_STUDIO_PIN in its private process environment. These are for controlled local integration. Avoid shell history, screenshots or launch configurations containing secrets.

## Work across devices

- Use the Office view to submit a brief. Restricted devices choose an authorized room. Pick a specialist in Rooms, or transfer only the text you review. No hidden room history crosses with a handoff.
- Inspect an assignment in Team, Time or the accessible ledger. Team shows the selected event’s source and destination. Pinch or use the zoom controls, pan while zoomed, and select a role for the individual partners and their permissions.
- In Time, curves record exchanges. The sender uses a heavier stroke. Asymmetric lenses open at recorded events. Links join participants. Rings mark evidence and checkpoints, crosses flag reversals. The horizontal scale combines elapsed time and event order. Scrubbing and replay never add new events.
- Compare histories, follow cause links, switch models, branch from an event, propose a revised mandate and inspect the before and after text in Review. An owner must decide. Saving a team starts fresh without model keys, private room history or the prior team’s permissions.
- Deep links take the forms agency://team/ID, agency://room/ID and agency://run/ID. They select visible content only. They cannot authorize work, add an account or approve a decision.
- Use the microphone button for on-device speech recognition. Text remains available if the selected language lacks an offline recognizer. Choose a fast profile and optional independent review profile. Device speech can start as complete sentences arrive. Host speech is requested after the fast answer completes. Turn revisions suppress replies after a change of direction. Hands-free local turns require local profiles. Hosted use requires confirmation. Conversations offer an explicit assignment or revision step.
- Decision notifications are generated by the connected client. Reopening the app retrieves the authorized snapshot and checks for changes. No remote push infrastructure is bundled.
- Mac shortcuts include ⌘⇧N for a brief, ⌘⇧D for Director, ⌘R to refresh, ⌘1–5 for sections, ⌘⇧J for the review window and ⌘⇧I for the legacy IPC monitor. The latter uses AGENCY_ORG_ID and AGENCY_BASE_DIR for its Unix socket.

## Verify

Run swift test in desktop/Agency for portable unit checks. To include a read-only connection probe, set AGENCY_TEST_ORIGIN and AGENCY_TEST_TOKEN_FILE to the office origin and a private token file. Use AGENCY_TEST_PIN for private HTTPS. The live check verifies the visible roster, graph, conditional snapshot, voice provider capabilities and any available artifact digest. It deliberately does not request inference, voice synthesis, access changes or publishing.

An Xcode archive, a successful compile, a paired-device listing and a launch are separate results. Confirm the device can open the named host and submit a room-scoped job before claiming a physical handoff. Test the real microphone, interruptions, background and foreground transition, keyboard, VoiceOver, larger text and both appearances on the specific destination.

## Install on an approved development device

An unsigned iOS bundle cannot be installed. In Xcode, use an existing authorized development identity and a profile that covers this app, the account and the device. The project uses xyz.etellis.agency.studio. The installation helper accepts a signed mobile app and the exact approved CoreDevice identifier. It checks the bundle, code signature and profile type before attempting installation and launch.

```sh
Scripts/install-signed-mobile "$DEVICE_IDENTIFIER" "$SIGNED_APP"
```

A successful launch does not establish pairing with the Studio host. Verify the room list and make a test assignment on the device. Use a separate disposable office for provider or decision tests.

## Platform references

The office uses [Apple’s materials guidance](https://developer.apple.com/design/human-interface-guidelines/materials) to separate controls from the background. [Applying Liquid Glass to custom views](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views) describes grouping and interactivity. The 27.0 SDK is the build baseline. A newer beta on a paired device still needs direct testing.

For a Mac process already given its Studio origin and token, set `AGENCY_STUDIO_LINK=agency://team/launch` to open the preset or `AGENCY_STUDIO_LINK=agency://run/JOB_ID` to inspect an existing job. The client resolves the identifier against the authorized state and keeps credentials out of the link.

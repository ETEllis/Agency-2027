# Office browser check

This test boots the actual Go host on a temporary loopback port, creates an empty data directory and opens the built-in web application. It never needs your personal office, a model account or a signing key. Use Node.js 22 or newer, npm and Go 1.24 or newer.

From the repository root, run the following.

```sh
go build -trimpath -o agency .
cd tests/browser
npm ci --ignore-scripts
npx --no-install playwright install chromium
npm test
```

If Chromium is already installed, skip the browser installation and point `AGENCY_TEST_BROWSER` at that executable. Use `AGENCY_BIN` to exercise a particular compiled host.

The check follows a film credit, opens the same six-role team, switches to a coding pair without losing a draft, starts the controlled local checkout, disconnects the browser and reopens the job at phone width. It verifies the 34% to 27% regression, the digest, the linked Team and Time controls, the resulting ZIP and two automated accessibility samples. The offline operation uses a real running server with the browser placed in offline mode. Physical mobile tests are separate.

The first visit checks that setup can be dismissed without losing the selected team. Discovery fixtures populate the first model menu and its detected reasoning levels, including local On and Off. An imported voice requires verification before playback. A second, isolated browser context exercises ChatGPT device sign-in, policy confirmation, model discovery, adjustable reasoning, a model test, voice selection, device linking, and scoped permissions using local response fixtures. It uses no live login or provider credentials. The browser tests also confirm that a ready office skips setup on a new device.

The same run also checks automatic and manual appearance changes, an unsent draft, the handset leaving and returning to the office, and a closed microphone track. It injects a silent Web Audio input for that lifecycle check. The separate material tests sample the continuous rounded strip, both edges, measured overlap, the camera speed curve, sound files and the rules for announcing a new result. Run `node --test materials.test.mjs` for these checks without starting Chromium.

# Your first brief

Open **Setup** in Agency. If you need the app, [choose your device](#where-to-start). If your work is already on another device, [link that office](#bring-a-second-device) first. Otherwise start here. An office is where Agency keeps your work and runs your models. You can type your first request without setting up a microphone, a payment method or a server.

| What you see | What to do |
| --- | --- |
| A local model is ready | Choose it. On a supported Mac, iPhone or iPad you may see **Start with Apple Intelligence**. |
| A free download with a size | Pick one model from [the list below](#choose-a-download). Approve that download and keep Agency open until the check finishes. |
| A connected account | Choose the account and a model. Check the destination and possible charges before allowing online access or running a test. |
| Nothing you want to use | Open **Advanced** for other connections or choose **Set up later**. You can return from Settings. |

When the office opens, select **Director**, type the following request and press **Go**.

> Write a two-sentence invitation to a picnic on Saturday at noon. Ask guests to bring a blanket.

Read the answer before sharing it. Check that it says *Saturday at noon* and mentions the blanket. You can copy the text or write a follow-up. In the browser, choose **How it happened** to reach **Team** and **Time**. In the apps, expand the work details. **Go** creates work in the office. Sending a message to someone requires a separate [Contact Desk](STUDIO_CONTACT.md) decision.

## Where to start

- **Android** — [Install and open the Android app](STUDIO_ANDROID.md). The full build runs its own office. You can start without a computer.
- **Mac, iPhone or iPad** — [Open the Apple app](STUDIO_APPLE.md). The mobile development build requires an approved device and signature.
- **Browser** — The [in-tab office](https://etellis.github.io/Agency-2027/desk/) is a release candidate target. Public availability is pending. When available, it runs in the tab without a terminal. For an existing office, open the private link from its owner instead.
- **Computer you control** — [Run an office](STUDIO_OPERATIONS.md#local-installation-and-upgrade) and open its browser interface. This option can keep working after you close a browser tab if the computer and office process stay awake.

### What a browser keeps

With persistent site storage available, the in-tab edition saves its office database and downloaded models in this browser profile. Open it in one regular tab. Use the same browser, profile and site address when you return. If the browser only offers temporary storage, closing the tab can lose your work. Private browsing, clearing site data or losing browser storage can erase work and downloads. Save important results separately. Keep the tab open while it works.

For the smallest in-tab trial, select **SmolLM2 360M** and keep the page open while it loads. If the browser cannot save the files, check site storage, free space and whether another tab already has the office open.

A browser displaying a computer’s office uses that computer’s data and models. Opening the in-tab edition creates a separate place to work. For account sign-in, device invitations and dependable unattended work, use an installed office or a server you control.

## What Agency checks

On a new office, local-only mode starts on. Setup looks for available local models, installed voices, saved connections and supported sign-in status. A desktop office also checks Ollama, LM Studio and MLX on that computer. An embedded mobile office checks its own capabilities. The scan skips neighboring computers and other apps’ private credentials. Availability checks do not turn on the microphone, synthesize a sample or submit your brief.

The owner can refresh the list after installing a model or voice. Local-only mode can show previously saved names. Allowing online services changes the policy for the office and lets connected providers refresh their lists. A listed model can still be unavailable to your account. A model test sends a short request and can use credits. You can turn local-only mode back on in Settings.

## Choose a download

The full builds include the software that runs local models. You choose which model files to fetch. Local inference needs no provider account or per-request payment. The download uses internet data and disk space. Leave extra room for installation and memory for the running model.

| Model | Approximate download | Choose it for |
| --- | ---: | --- |
| SmolLM2 360M | 386 MB | Simple English drafts on a device with limited storage |
| Qwen3 0.6B | 639 MB | Short text conversations |
| Qwen3.5 0.8B | 738 MB | Text, planning and photos |
| Liquid LFM3 Omni 2B | 1.39 GB | Text, photos, English transcription and local speech |

Sizes are decimal totals for the files in the [model manifest](../internal/studio/starter-packs.json). The screen may round them differently. The manifest lists each source, version, license, file size and checksum. Review the Liquid Open License before commercial use.

1. Open **Other free models** on Apple, **Choose another local model** on Android, or the free model picker in the browser. Select the exact name you want.
2. Choose the download button showing its size. If the files are already installed, choose **Use this model** or **Start with this model**. When the office is on another computer, the download goes there.
3. Agency checks the files and asks the model for a short local response before selecting it. If the transfer stops, select the same model to resume or retry. Use **Pause download** where offered. Check storage and the connection before retrying a failed check.
4. Check the active model in the office. Switching downloads replaces the active starter model. Work using the previous one may pause. Review it before resuming.

If the download choices are missing, check which office you joined and whether its build includes the local engine. Owners can also use a running local service under **Advanced**. A local address can point to a proxy, so confirm where that service actually runs its models before sending private material.

## Connect an account

### ChatGPT

On the device running an eligible office, choose **Sign in with ChatGPT** or **Continue with ChatGPT**. Approve online access if requested. Complete sign-in on OpenAI’s page and return to the same device. If the browser window was blocked, use the sign-in link in Setup. Cancel or restart an expired request there.

For a direct sign-in, Agency opens a temporary local return address on the same device. It uses the OAuth authorization code flow with PKCE. A linked device cannot finish that local authorization for the host. Having the ChatGPT app installed is only a hint. Agency needs its own approval. On a computer with an existing [Codex sign-in](https://developers.openai.com/codex/auth/), Agency can use that client’s session. If it shows a one-time device code, enter it only on the OpenAI page it opens. Keep the code private.

Choose a model from that account and confirm a test if prompted. Plan limits apply. OpenAI API keys and hosted speech have separate access and billing. To remove a direct connection, use **Sign out of ChatGPT** on the device where you connected it. Check the account settings if Agency cannot confirm revocation. A Codex-managed session is managed in Codex.

### API keys

Choose the **provider first**. Check its name and address, then paste one complete key into its private key field. With online access enabled, supported providers can look up the catalog as soon as you paste. That request uses the key. Save or connect only after you have reviewed the choices. Never put a key in a brief, room message or invitation.

- For **Refuseless**, select **Refuseless** before pasting your `abl_` key. The preset uses `https://api.refuseless.com/v1`. Pick a returned model and a reasoning level offered for that model. Leave **Automatic** selected when unsure.
- OpenAI API, Anthropic, Google Gemini and OpenRouter have dedicated presets. DeepSeek, Z.ai, Kimi, Qwen International, MiniMax, xAI, Mistral, Groq, Together and Fireworks use compatible endpoints. Verify the account region and deployment.
- For another provider, use **Advanced** and verify the full HTTPS API address. Use **Find models** or enter the exact model ID. Custom destinations require a manual check.

Reasoning options can come from the provider or a known model setting. A model change can change the options. Test before making a profile the default. New assignments use the default unless you choose another profile. Existing assignments retain their selected profile.

## Optional next steps

- [Choose a voice](STUDIO_VOICE.md) or leave playback off. A speaking voice, microphone recognition and the model that answers are separate choices.
- [Add a photo or short recording](STUDIO_OPERATIONS.md#add-a-photo-or-recording) and check the suggested text before adding it to a brief.
- [Repeat completed work](STUDIO_OPERATIONS.md#keep-doing-this) manually or approve a schedule.
- [Try a practice message](STUDIO_CONTACT.md) without contacting anyone.
- [Keep working while away](STUDIO_HOSTING.md) with a private network or an always-on office.

## Bring a second device

1. Leave the original office running. Put both devices on the same Wi-Fi or private network. On the owner device, open **Link my device** or **Invite another device**. Give it a name and create an owner invitation.
2. Share the link privately with your own device. On Apple, scan the QR code or choose **Link an existing office**. On Android, use **Advanced → Paste device link**. For a server with trusted HTTPS you can also open its one-use web link.
3. Check the destination against the issuing device. The app checks the private certificate against the fingerprint in the invitation. Compare fingerprints wherever displayed. Confirm on the receiving device and look for the same room and a familiar result. Each invitation works once, expires in five minutes and grants full owner access. A newer invitation from the same issuer replaces the previous one.
4. For a collaborator, issue access limited to the rooms they need in **Settings → Devices** or **Devices and access**. Revoke lost or retired devices there. Disconnecting on a device clears its local pairing.

Linked devices use the office’s history and permitted model connections. The invitation carries no provider keys. Microphone permissions, device voices and unsent brief text are local to each device or window. Saved Contact Desk drafts belong to the office. If the original device sleeps, you may lose access. Creating a second office keeps its work separate. To move responsibility between two independent offices, follow the [handoff guide](STUDIO_SYNC.md).

## Connection references

The [provider directory](../internal/studio/scan.go) lists the supported addresses, account links and host environment settings. The [catalog code](../internal/studio/setup_catalog.go) shows which reasoning controls the app can display. Check the relevant provider’s model settings for [OpenAI](https://developers.openai.com/api/docs/guides/reasoning), [Anthropic](https://platform.claude.com/docs/en/build-with-claude/effort), [Gemini](https://ai.google.dev/gemini-api/docs/thinking) or [Ollama](https://docs.ollama.com/capabilities/thinking).

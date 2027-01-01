# One office, more than one device

Open the app and choose where to work. If you have an office on another device, use **Link my device** to join it. Otherwise, you can start on this device. Open **Setup** in Settings to return later.

## Let Agency look first

Setup automatically checks the office for available connections. Pick an actual model or voice from the results. Use **Scan again** after connecting another service, or **Manual setup** for a custom connection. You can leave setup without a test or a payment.

The search checks your saved Agency profiles, the signed-in Codex client, installed device voices and the standard loopback addresses for Ollama, LM Studio and MLX. It checks known environment settings only for their corresponding official API destination. Other computers on the network and other apps’ credential stores are outside the search. The scan does not start a model, request microphone access, generate speech or send an example prompt. The inventory is visible to owners only.

With local-only routing enabled, previously verified model names and saved voice names may appear. Allow hosted services to refresh connected provider catalogs. A saved voice name by itself cannot authorize playback. Device voices, your ElevenLabs library, Fish Audio and OpenAI audio have distinct access requirements. API services may still require you to complete sign-in in their account portal and provide a scoped key once. Once connected, other owner devices using this office can choose the same connections.

### Providers

The choices draw on [OpenRouter’s observed usage](https://openrouter.ai/state-of-ai/2026) and [Vercel’s provider leaderboard](https://vercel.com/ai-gateway/leaderboards/providers). Both describe their own networks. Demand for a model and the ability to connect directly to its publisher are different questions.

| Connection | What to expect |
| --- | --- |
| ChatGPT | [Codex-managed account sign-in](https://learn.chatgpt.com/docs/app-server), available models and their reported reasoning levels. |
| OpenAI API, Anthropic, Gemini, OpenRouter | Dedicated adapters. [OpenAI](https://developers.openai.com/api/docs/guides/reasoning), [Anthropic](https://platform.claude.com/docs/en/build-with-claude/effort) and [Google](https://ai.google.dev/gemini-api/docs/thinking) document different model controls. |
| [DeepSeek](https://api-docs.deepseek.com/), [Z.ai](https://docs.z.ai/api-reference/introduction), [Kimi](https://platform.kimi.ai/docs/get-your-api-key), [Qwen](https://help.aliyun.com/en/model-studio/base-url), [MiniMax](https://platform.minimax.io/docs/api-reference/text-openai-api) | Preset API destinations for compatible text models. Check your key’s region. The Qwen shortcut uses the international endpoint. |
| [xAI](https://docs.x.ai/), [Mistral](https://docs.mistral.ai/api/endpoint/models), [Groq](https://console.groq.com/docs/openai), [Together](https://docs.together.ai/docs/inference/openai-compatibility), [Fireworks](https://docs.fireworks.ai/tools-sdks/openai-compatibility) | Supported through compatible endpoints. Some services require a model ID or a deployed endpoint. Test access before selecting a default. |
| [Ollama](https://docs.ollama.com/capabilities/thinking), LM Studio, MLX | Installed local models. A model may expose an on/off switch, multiple levels, or no adjustable reasoning. |
| [ElevenLabs](https://elevenlabs.io/docs/api-reference/voices/search), [Fish Audio](https://docs.fish.audio/cli/authentication) | An authorized key can load the account’s voice names. Read and synthesis permissions can differ. |

## Pick a model

- **ChatGPT.** On a computer with [Codex](https://developers.openai.com/codex/auth/) installed, continue with the existing ChatGPT session or follow the official device sign-in. The prompt opens the OpenAI sign-in page. Enter the temporary code there. Agency never needs your ChatGPT password. An account session tells you who is signed in. **Test model** checks whether that account can actually use the chosen model. Sign-in alone does not include API billing or a separate voice service.
- **Model API.** You can start on a phone or tablet with an API key. Select OpenAI, Anthropic, Gemini, OpenRouter or a compatible service. For a custom connection, enter the provider’s HTTPS API base URL. Check where you are sending the key. Hosted catalog access and tests need your approval. A model test can consume credits or plan usage.
- **Local model.** On a computer, choose Ollama, LM Studio or MLX and use an installed model. The app downloads no weights. Another device can use this computer’s models when it joins this office. The mobile app includes an office runtime. It does not contain a language model or the desktop Codex executable.

The model picker shows the levels reported by your connection. Some providers publish only a list of names. For recognized models Agency can use a documented range. For others, leave reasoning on Automatic. A local model may have an on/off switch. Its advertised maximum context is independent of how much memory your device has.

Test the connection before making it the default. New briefs use that default. An existing assignment keeps its original model until you switch it. A restricted participant cannot enable paid routing or change the office default.

## Give the Director a voice

Choose a speaking model and, optionally, a second model to review the answer. Keep a local model and a local voice for automatic turns. With a hosted model or paid voice, review the request before sending it.

Try device playback first. For a provider voice, add the voice service key, load the available voices, choose the voice and model, then preview it. ElevenLabs, Fish Audio and OpenAI use separate credentials. Paid synthesis requires a deliberate action. Each device asks permission for its own microphone. The handset starts a conversation. Ending a call releases audio input.

## Bring a second device

1. On a device that already has your work, select **Link my device**. Open **Settings → Devices** to find it again. Give the new device a name and choose **Create owner invitation**.
2. Keep the devices on the same Wi-Fi and leave the original office running. On Apple devices you can scan the QR with Camera. You can also privately copy the invitation and paste it on the receiving device. Check the fingerprint before confirming.
3. Choose **Connect this device**. The link expires in five minutes and works once. The device gets its own revocable access. You can use the same model settings, voice assignments and history without copying provider keys.
4. Revoke a lost device in **Devices**. Owner access is broad. For someone who needs only selected rooms, create a restricted pairing instead.

A saved pairing reopens that office when it is reachable. The active office stores its own work. Starting a new office does not merge it with another one. A change of network, certificate or local address can require a new link. A phone acting as the primary office can be suspended in the background. For uninterrupted operation, use a computer that stays awake or a [host you control](STUDIO_HOSTING.md).

## Browser and terminal

The browser opens with a one-use link from the desktop launcher. From a terminal on the same computer, use the following commands.

    ./agency studio serve --open
    ./agency studio setup

Use the first command to start an office. Run the second in another shell to open setup for an office that is already running. The terminal interface also accepts the command /setup. Keep the same office folder if you move between clients.

The native apps verify the invited office’s HTTPS certificate fingerprint. Browser clients require a trusted HTTPS address or a local connection. A deployment can opt in to browser invitations with AGENCY_PUBLIC_URL set to its actual HTTPS origin. Keep that address private. A web invitation can connect the first person who uses it as an owner.

# Talk to the Director

A conversation can start on one paired client and resume on another in the same room. Studio keeps the full transcript on the office host. An utterance can change the conversation. Launching or revising work requires the user's deliberate action in Studio.

## The handset

Press the silver handset in the office to talk. The narrow band around the key unfolds into a floating Möbius strip. The Director panel moves out of the way. Tap the strip to stop the microphone. On a keyboard, Escape returns to the panel. Stopping capture does not wait for the return animation.

To read or type without capturing audio, choose **Director conversation** in the browser menu, use the Director controls on Apple, or hold the Android handset. In the browser, drag the floating strip to reposition it. With the strip focused, use arrow keys to move it and **I** to interrupt a reply while keeping the microphone open.

The strip leans in on input and reverses the color sweep on output. A warm gold highlight is reserved for overlapping measured input and playback. Where a speech engine exposes only timing, the app can show a speaking cue without inventing an audio level. The renderer never stores audio. Reduce Motion holds a still pose. Native haptics depend on the device. Interface cues stay quiet while listening or speaking.

An automatic local turn requests `localOnly` on the turn itself. The server resolves the speaking and review profiles independently and checks each resolved profile before generation. An unavailable, metered or hosted route cannot silently replace an automatic local one. A local endpoint is still a trust boundary. Use only a server you know runs inference on the intended machine.

## Start locally

1. Start the host with `agency studio serve --home /path/to/private-office --open`. Pair a client using the host's single-use URL or an authorized device token. Leave the office in local-only mode for private tests.
2. In model settings, connect the local endpoint on the **host**. Select a fast profile and optionally a separate review profile. A phone connected to the host uses those same profiles. A profile may point to an open-weight server. Model type or tuning does not change office permissions.
3. For speech recognition on the host, install [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and set `AGENCY_WHISPER_MODEL` to an absolute path to a compatible checkpoint before starting Studio. The optional `AGENCY_WHISPER_LANGUAGE` defaults to `en`. Use a multilingual model when selecting another language. The client can also use device recognition where available.
4. Choose a voice. The host lists installed macOS voices through `say` or uses the default `espeak-ng` voice on Linux. No remote service is required. With neither engine installed, use device playback or read the transcript.
5. Use a headset or enable echo cancellation. Browser microphone capture requires a secure context such as loopback or HTTPS. The device remains responsible for microphone permission, local echo handling and stopping buffered playback on a new utterance.

For a reproducible English test, the [MIT-licensed base.en checkpoint](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-base.en.bin) is about 148 MB. Downloading it is optional.

```sh
export AGENCY_WHISPER_MODEL="$PWD/ggml-base.en.bin"
curl -fL https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin -o "$AGENCY_WHISPER_MODEL.part" &&
  printf '%s  %s\n' a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002 "$AGENCY_WHISPER_MODEL.part" |
    shasum -a 256 --check &&
  mv "$AGENCY_WHISPER_MODEL.part" "$AGENCY_WHISPER_MODEL"
```

Keep model files outside the repository. Validate the checksum before launching. This is a separate open-source model downloaded from its publisher. No voice asset, commercial API credential or model weight ships with Studio.

## Choose a provider

Provider connections, saved favorites, agent assignments, speech model controls, live audio and reasoning profiles are independent. Connecting two accounts does not make either one an implicit fallback. The host can use the platform credential store or read `ELEVENLABS_API_KEY`, `FISH_API_KEY` and `OPENAI_API_KEY` from its launch environment. An environment value remains available after clearing a stored credential. Never put provider keys in a preset, URL or repository. A ChatGPT login is separate from OpenAI voice API billing.

| Path | Audio and models | What Studio implements |
| --- | --- | --- |
| Local | [whisper.cpp](https://github.com/ggml-org/whisper.cpp), host synthesis or client speech | Real microphone transport, periodic local partial recognition and final transcription, Studio profile selection, returned WAV speech. The host synthesizes a complete utterance before returning its WAV. |
| ElevenLabs | [Scribe realtime](https://elevenlabs.io/docs/api-reference/speech-to-text/v-1-speech-to-text-realtime), [streamed TTS](https://elevenlabs.io/docs/api-reference/text-to-speech/stream), [library](https://elevenlabs.io/docs/api-reference/voices/search) and [design](https://elevenlabs.io/docs/api-reference/text-to-voice/design) | Scribe V2 Realtime for 16 kHz speech, Scribe V2 for recordings, selectable TTS models with speed, stability and similarity, workspace search and design previews. Both conversation profiles remain under Agency's control. |
| Fish Audio | [Realtime recognition](https://docs.fish.audio/api-reference/endpoint/websocket/asr-realtime), [file transcription](https://docs.fish.audio/features/speech-to-text), [TTS](https://docs.fish.audio/api-reference/endpoint/openapi-v1/text-to-speech), [catalog](https://docs.fish.audio/api-reference/endpoint/model/list-models) and [design](https://docs.fish.audio/features/voice-design) | Transcribe Stream 2 for streaming and Transcribe 2 Pro for recordings, workspace and public catalog search, S3 Pro and supported S2/Drama variants, speed, temperature, top-p and design previews. The host validates model names to avoid accidental fallback to a differently billed model. |
| OpenAI modular | [Live transcription](https://developers.openai.com/api/docs/guides/realtime-transcription), [file transcription](https://developers.openai.com/api/docs/guides/speech-to-text) and [Realtime read-aloud](https://developers.openai.com/api/docs/guides/text-to-speech) | GPT Live Transcribe and GPT Transcribe with separate profiles for speaking and review. Realtime 2.1 Mini returns a 24 kHz WAV after the read-aloud request completes. |
| OpenAI native | [GPT-Live 1.2](https://developers.openai.com/api/docs/models/gpt-live-1.2) over [WebSockets](https://developers.openai.com/api/docs/guides/voice-websockets) with [client delegation](https://developers.openai.com/api/docs/guides/live-delegation?delegation-mode=client) | Simultaneous input and output. GPT-Live owns the speaking voice. A chosen Studio review profile handles delegated checks. Its answer goes back to OpenAI for spoken delivery. The user must consent to a metered session and that data transfer. |

[ElevenLabs custom LLM](https://elevenlabs.io/docs/eleven-agents/customization/llm/custom-llm) supports a compatible chat or Responses endpoint on eligible agents. The vendor excludes a custom LLM combined with its Realtime model mode. Speech Engine is another hosted bridge that needs separately provisioned infrastructure. [Fish Realtime](https://docs.fish.audio/features/fish-realtime) uses its own speech-to-speech model. [Fish Duplex](https://docs.fish.audio/api-reference/endpoint/websocket/duplex-api-converse) supports an application-owned LLM over a distinct binary protocol. The ElevenLabs and Fish integrations above use separate STT and TTS adapters. Studio does not silently create a hosted agent, Speech Engine or vendor-managed call.

### Billing and privacy

- Explicitly choose a hosted path before sending audio. The Studio host performs network calls and keeps provider credentials out of the clients. Hosted recognition transmits microphone samples. TTS sends the requested text. A cloud model can receive room evidence and conversation context. In native Live, the selected backend may be local but the native voice conversation is hosted.
- Sessions and generation may incur charges. Check [ElevenLabs](https://elevenlabs.io/pricing/api), [Fish Audio](https://docs.fish.audio/developer-guide/models-pricing/pricing-and-rate-limits) and [OpenAI](https://developers.openai.com/api/docs/pricing) before use. Provider access, rate limits, available voices and cost depend on the actual account. Studio does not estimate an account balance from an API key.
- A library preview uses the provider's existing audio when a trusted preview link is available. A missing hosted clip returns an error. Generating a new sample requires a separate synthesis request. Voice design previews are generated on demand and may be billed. Design does not create or clone a permanent provider voice. Use only authorized voices and disclose synthetic speech to listeners.
- Synthesis permits one explicit local fallback before speech starts. It does not retry remote generation or switch to a paid model. Switching to local-only cancels active hosted requests. Revocation cancels connected voice handlers. Delivered audio cannot be recalled.
- Private transcripts and settings live in the host's voice directory. Session lookup checks room access before reading history. Audio files used for local decoding and synthesis are created with private permissions and removed when the operation returns. After a host crash, inspect the private directory for residual temporary audio. Protect backups like the rest of the office.

## Client contract

All paths below start with `/api/voice/`. Use the authenticated Studio session cookie on a same-origin connection or a bearer token in the Authorization header. Never send tokens in query strings. Send JSON with `Content-Type: application/json` except where noted. Native clients should use HTTPS and WSS off loopback.

| Method and path | Behavior |
| --- | --- |
| GET `settings` | Reports effective local-only policy, connected provider flags, model choices and voice preferences. Configured and ready flags reflect host state. Only a successful provider request verifies credentials. |
| POST `key` | Owner stores a provider credential. Fields are `provider` and `key`. Blank key requests deletion. |
| GET `voices?provider=fish&q=coast` | Returns `voices` and a cursor named `next`. Pass it as `cursor`. For Fish the default is the workspace. Add `public=true` to search public voices. Voice IDs include a provider prefix. |
| POST `settings` | Owner updates selections. `favorite` toggles a voice ID. `agent` plus `assigned` updates the assignment. `options` is keyed by provider. |
| POST `design` | Owner supplies `provider`, `description` and optional `text`. Returns base64 candidates with MIME types. ElevenLabs needs a description of 20–1000 characters and a script of 100–1000 characters if provided. Fish accepts up to 150 script characters. |
| POST `transcribe?provider=local` | Up to 60 seconds of mono 16 kHz PCM16 little endian with `audio/pcm` or `audio/wav`. Returns text and processing latency. |
| WS `listen?provider=local` | Wait for `ready`. Send binary PCM16 as above in frames up to 64 KiB. Send `{"kind":"commit"}` and wait for `final` before the next utterance. `partial` is provisional. `clear` discards buffered local audio. For a hosted stream with queued audio this closes the connection so providers cannot accidentally join two turns. |
| POST `turn` | Send `room`, `text`, `fast`, optional `job`, `session`, `deep` and the last known `revision`. The server streams SSE JSON events with `kind`, `lane`, `revision`, `profile`, `text`, and `latencyMs`. Use an empty deep profile to decline review. |
| POST `speak` | Supply `voice` or `agent`, `text`, optional `options`, `fallback` or `preview`. Include `room`, `session` and `revision` when rendering a Director reply to discard obsolete output. The `X-Agency-Voice` response header identifies the rendered voice. |
| POST `interrupt` | Pass `room`, `session` and the active `revision`. The client should immediately clear queued playback and abort its previous audio request. HTTP 409 indicates a newer revision. |
| GET `transcript?room=office&session=director` | Reload persisted events after a reconnect. `after` selects only newer revisions. For a partially received turn, omit the cursor to fetch its remaining events. |
| WS `live` | Send a consent frame with `kind=start`, `consent=true`, `provider=openai`, `room`, `deep`, optional `voice` (marin or cedar), `session`, `job`, and `maxSeconds` (default 300, maximum 3600). Send continuous 16 kHz mono PCM after `ready`. Play binary PCM responses at 24 kHz. Use `interrupt` to clear buffered output and `close` to end. If no microphone packets arrive for 20 seconds the host closes the call. |

Native Live emits caption fragments without definitive turn boundaries. Studio groups fragments for display, stores the transcript, cancels obsolete delegated reviews and sends a close request when the connection ends. A transport failure may prevent a final provider acknowledgement. Check provider usage if a call disconnects unexpectedly. There is no automatic paid reconnect.

## Verification

```sh
go test -count=1 -v ./internal/studiovoice
go vet ./internal/studiovoice
AGENCY_TEST_LOCAL_AUDIO=1 AGENCY_TEST_VOICE='local:Samantha (English (US))' \
  go test -count=1 -v ./internal/studiovoice -run TestLocalSpeechRoundTrip
```

The default suite uses loopback WebSocket peers, fake provider HTTP responses and independent model callbacks. It checks consent, credential separation, interruption, cancellation on disconnect and device revocation, transcript recovery, stale revision rejection, local-only switching, voice options and provider-specific wire formats. The opt-in test requires a compatible host voice and a local Whisper model. It measures host synthesis and WebSocket recognition after commit using synthetic speech. It does not exercise a physical microphone, echo in a room, a live handset or a paid provider. To verify those, explicitly choose and authorize a provider, interrupt a long reply from a paired phone, change the instruction, then inspect the transcript and the linked job on another device. No stale audio should resume and no action should run without confirmation.

## Optional CPU-only worker

On a Mac using the Homebrew builds of whisper.cpp and ggml, `tools/speech/build` compiles an optional decoder. Select the CPU backend that matches the host. Verify installed paths and model licenses before redistribution. The launcher does not bundle model weights or third-party native libraries.

```sh
mkdir -p "$HOME/.agency/bin"
tools/speech/build "$HOME/.agency/bin/agency-listen"
export AGENCY_WHISPER_HELPER="$HOME/.agency/bin/agency-listen"
export AGENCY_WHISPER_CPU_BACKEND="$(brew --prefix ggml)/libexec/libggml-cpu-apple_m4.so"
export AGENCY_WHISPER_BLAS="$(brew --prefix ggml)/libexec/libggml-blas.so"
```

The backend example is for Apple M4. Use a path from `ls "$(brew --prefix ggml)"/libexec/libggml-cpu-*` appropriate to the machine. Set `AGENCY_WHISPER_MODEL` to a compatible local file. Set these environment variables before starting the host. No device or role can choose an executable or backend path through the API. If you change host libraries, rebuild the helper. To use the stock executable instead, unset the three worker variables.

The CPU worker starts a private subprocess for each bounded decode, reads 16 kHz mono PCM from stdin, discards cross-utterance context and sends back text. This avoids loading unrelated GPU libraries and creating temporary audio files on that path.

One verification machine with very little startup disk space took 21.93 seconds to recognize a synthetic sample with a cold stock CLI invocation. The worker recovered the same sentence in a loopback WebSocket test 1.89 seconds after commit. That single observation measures software only. Compare repeated samples with a real microphone, your installed voice, host load and model before treating it as a target.

For the optional check, use an exact installed name, including language qualifiers. For example, read the local catalog in the app or run `say -v '?'`. Omit `AGENCY_TEST_VOICE` to try the system default.

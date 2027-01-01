# What to test when the agent changes

A useful comparison starts with a particular job. Can I give it to one person or model, leave, and return to an explanation of what changed and who can act?

| Pattern | Evidence from the referenced product | Agency implementation | Test or limitation |
| --- | --- | --- | --- |
| Personal, persistent assistant | [ChatGPT dots](https://learn.chatgpt.com/docs/dots) describes a cloud computer, ongoing work and surfacing decisions | The Director accepts one assignment, recurring schedules and notifications inside the office | Test an actual wake and a denial. A powered-off local computer cannot do inference. |
| Specialist team | [Grok Bot](https://docs.grok.com/grok-bot/get-started) describes bots sharing a cloud computer and turning successful work into routines | A job freezes a team version and participants. Roles can issue a limited handoff and suggest a reusable team from actual completed runs | Compare role coverage with output and costs. A larger roster can waste calls. |
| Chat and proactive attention | [Claude Duet](https://claude.com/resources/articles/claude-duet) describes proactive work, prioritization and connected tools | Quiet hours, pending decisions and an interruptible Director connect an instruction to work in a particular room | Do not infer bidirectional offline reconciliation from a proactive assistant. |
| Remote session | [Claude Code Remote Control](https://code.claude.com/docs/en/remote-control) works against a live computer. [Codex environments](https://learn.chatgpt.com/docs/environments/modes) distinguish local, worktree and cloud execution | A phone can address the selected host. An authorized second host can take over a single room's work | `scripts/studio-continuity` stops the source process and reconciles both histories. This is a two-process experiment on one machine. |
| Isolated identities | [OpenClaw multi-agent routing](https://docs.openclaw.ai/concepts/multi-agent) gives agents separate identities and routes | A guest can only see assigned rooms. Transfers copy the exact approved message. Roles have separate declared capabilities | Revoked tokens, cross-room access and deliberate handoff each need their own test. |
| Delegated conversation | [OpenAI Agents SDK handoffs](https://openai.github.io/openai-agents-python/handoffs/) allow input filters to control the receiving agent's history | Checkpoint branches retain artifacts. A model switch invalidates late output and resumes unfinished work | Exercise a switch inside a running job and verify the old worker cannot write. |
| Coding | [Codex sign-in](https://learn.chatgpt.com/docs/auth) depends on client and account eligibility | Existing terminal coding shell plus a patch and independent review workflow. The isolated Go runner compiles to WASI with a bounded interpreter | Standard-library Go packages have executable checks. Other source formats require a separate review and test step. |

The comparison uses product documentation and reproducible Agency checks. It does not establish relative adoption or uniqueness. The launch test is unusually direct. Open a production credit, inspect the actual work, then give the same roles a different assignment with no inherited history.

## Inference and routing

The inference host keeps a profile per connection. A route has no automatic cross-provider fallback. A test call can negotiate an unsupported effort, independently of a real task. Credentials belong to the selected endpoint, and pairing does not export them.

- [Ollama](https://docs.ollama.com/api/chat) streams newline-delimited chat. [Thinking options](https://docs.ollama.com/capabilities/thinking) vary by model. Local operation depends on an actual on-host model.
- [OpenAI Responses](https://developers.openai.com/api/docs/guides/streaming-responses), [Anthropic Messages](https://platform.claude.com/docs/en/build-with-claude/streaming) and [Gemini](https://ai.google.dev/gemini-api/docs/text-generation) have different incremental events and completion signals.
- [LM Studio](https://lmstudio.ai/docs/developer/openai-compat), [MLX LM](https://github.com/ml-explore/mlx-lm/blob/main/mlx_lm/SERVER.md), [OpenRouter](https://openrouter.ai/docs/api/reference/streaming) and other compatible endpoints retain their own URLs, policy and capabilities. Test a specific model before enabling a standing assignment.
- The local checks used installed Ollama, an OpenAI-compatible CPU inference server and a signed-in Codex CLI. HTTP fixtures for other providers verify protocol handling. No hosted compatibility or billing promise follows from a fixture.

# Contact desk

Give a room a private way to receive a request, or let a specialist prepare a reply for its owner. Email, SMS and phone identities are optional. New offices start in **sandbox**. Local tests exercise the real permissions, storage, review flow, limits and room alerts without contacting a provider.

## Try the complete private path

1. In a room that already has a specialist, open the owner's Contact desk. Keep delivery in sandbox.
2. Assign `desk@example.org` to that role. For SMS or calls use a fictitious test identity such as `+12025550101`. An identity is unique by channel and address. Shared identities can be granted to other current members of the same room.
3. Simulate an inbound request from `guest@example.net` or `+12025550102`. Inspect the private message and the corresponding room alert. Incoming text is untrusted, even when a genuine provider sent the webhook.
4. Authorize that exact recipient and actor. The default permission covers a single delivery attempt. A durable permission remains until revoked. Both still require separate review of every draft.
5. Prepare a reply, inspect the exact sender, recipient and text, then approve it. Approval leaves the message queued. Use **Record sandbox send** to finish. The receipt must show `sandbox`. No network request occurs.
6. Try delivering the same draft again or reusing its spent grant. The server must refuse another dispatch. A new permission is required when switching between sandbox and live.

## Choose providers deliberately

The following are examples from the public US pricing pages checked on January 1, 2027. Confirm actual account eligibility, pricing, jurisdiction, messaging registration, allowed destinations, number capabilities and recipient consent directly with the provider before enabling live use.

| Service | What is needed | Billing considerations |
| --- | --- | --- |
| [Resend](https://resend.com/docs/api-reference/emails/send-email) | A verified sending domain, appropriate API key permissions and an existing sender address. For inbound delivery, configure [receiving](https://resend.com/docs/dashboard/receiving/get-email-content) on a dedicated subdomain and the `email.received` webhook. | [Listed Free plan](https://resend.com/pricing) includes 3,000 emails per month with a 100-per-day limit. Verify inbound, overage, domain and retention allowances. Do not replace the MX records of an active mailbox without a migration plan. |
| [Twilio SMS](https://www.twilio.com/docs/messaging/api/message-resource) | An SMS-capable number controlled by the account and a permitted destination. Check [trial restrictions](https://www.twilio.com/docs/usage/trials/try-out-sms) and sender registration. | [US SMS pricing](https://www.twilio.com/en-us/sms/pricing/us) lists $0.0093 per local-number SMS segment in each direction before carrier, registration and number charges. Long messages and Unicode can increase billed segments. |
| [Twilio Voice](https://www.twilio.com/docs/voice/api/call-resource) | A voice-capable number or eligible verified outbound caller ID. Outbound messages use a fixed synthetic-voice disclosure, the approved text and hangup. Inbound calls can optionally collect a spoken message. | [US local pricing](https://www.twilio.com/en-us/voice/pricing/us) lists $0.014 per minute outbound, $0.0085 inbound and $1.15 per month for a local number. Speech recognition, destination, number type and other features can add cost. |

A provider's trial is separate from the built-in sandbox. [Twilio test credentials](https://www.twilio.com/docs/iam/test-credentials) have limited scope and may be unavailable to newly created accounts. The local sandbox and test suite do not need them.

## Connect an existing account

The owner can save credentials through the contact settings page. Studio uses its host credential store and otherwise reads the corresponding process environment variable. Clearing a stored value leaves any environment value intact. Never paste credentials into a shared room, template, command argument, launch metadata or repository.

| Settings name | Host environment variable | Use |
| --- | --- | --- |
| `resend` | `RESEND_API_KEY` | Send email and retrieve permitted inbound plain text |
| `resendWebhook` | `RESEND_WEBHOOK_SECRET` | Verify Resend's signed event body |
| `twilioSid` | `TWILIO_ACCOUNT_SID` | Identify the account |
| `twilio` | `TWILIO_AUTH_TOKEN` | Authenticate calls, SMS and the default webhook signature |
| `inbound` | `AGENCY_CONTACT_INBOUND_TOKEN` | Optional separate bearer secret for a trusted private intake bridge |

Use a [verified HTTPS origin](STUDIO_HOSTING.md). Set the public origin to the exact host name with no path, credentials, explicit port or query string. Set an office rate between 1 and 60. Incoming and outgoing operations each have their own rolling one-minute allowance. This is a message limit, not a monetary cap. Leave the local-only policy in place until the owner approves a hosted integration. Enabling live mode never delivers pending drafts automatically.

### Incoming traffic

Configure only the needed POST destinations. All belong on the configured origin. The host accepts direct TLS or TLS from a loopback reverse proxy that preserves Host and sets the forwarded protocol. Requests with a different host, additional query parameters or an unauthenticated payload are rejected.

| Path | Required evidence and handling |
| --- | --- |
| `/api/contact/resend` | Use the [Resend email event](https://resend.com/docs/webhooks/emails/received) and [Svix verification](https://docs.svix.com/receiving/verifying-payloads/how-manual). The host checks the raw body, timestamp within five minutes, message identifier and signature before fetching plain text for a recognized recipient. The event must identify exactly one configured destination. HTML and attachments do not enter the room. |
| `/api/contact/twilio` | Use Twilio's default [signed POST form](https://www.twilio.com/docs/usage/webhooks/webhooks-security) with account auth token and the exact callback URL. The host checks the account SID and all single-valued parameters. Only the default signature mode is supported. Incoming SMS never generates an automatic human reply. STOP and equivalent supported provider opt-out signals disable grants to that recipient. A new inbound message cannot award privileges. |
| `/api/contact/inbound` | A trusted adapter may POST JSON fields `id`, `channel`, `from`, `to`, `subject` and `text`. Use a separate high-entropy bearer secret of at least 32 characters. Keep `id` stable across retries. This token cannot authorize drafts, grant permissions or deliver messages. |

The call handler records an incoming call notification and rejects the call by default. Enable **voice capture** only after arranging the appropriate notice and permission. With capture enabled, [Twilio Gather](https://www.twilio.com/docs/voice/twiml/gather) plays a fixed notice, transcribes the spoken message and returns it for private review. It is a one-message intake path. An interactive Director conversation uses [Studio Voice](STUDIO_VOICE.md) independently.

## Delivery contract and recovery

`GET /api/contact/state` and `POST /api/contact/action` are owner-only. Use JSON and a distinct `Idempotency-Key` per operation. Preserve the same key on an interrupted request until checking whether the action was recorded.

- `identity` binds name, address, channel, room and actor. `grant` permits one exact actor and recipient. `revoke` invalidates the permission. `simulate` feeds a sandbox inbound message without provider credentials.
- `configure` updates live mode, callbacks, rate and optional voice capture. `key` stores a credential. Clearing a key requires an empty value and explicit `confirm: true`.
- `draft` accepts a grant, message text, optional reply reference and a subject. Live email needs a nonblank subject. `decide` accepts or declines that draft. A draft is immutable. Correct it by denying it and creating a new one.
- `send` requires an approved ID and `confirm: true`. Live delivery requires a valid role, grant, current host ownership, online policy and provider configuration. If ownership is unresolved, the draft stays approved for later reconciliation. The local queue and credentials never follow a job automatically.
- Before contacting the provider, Studio saves its reservation and consumes any one-use permission. Provider acceptance yields `accepted`, which does not establish delivery or pickup. Resend receives a stable [idempotency key](https://resend.com/changelog/idempotency-keys). A timeout, lost receipt or interrupted host can yield `uncertain`. Studio never retries an uncertain message automatically.
- Verify an uncertain result in the provider account. Use `resolve` with its local message ID, `confirm: true`, `approve: true` and the actual provider receipt ID in `text` to record acceptance. Use `approve: false` for a confirmed failure. Neither resolution sends a message. Reconcile before creating a replacement.

The private `contact/contact.json` file contains message bodies, addresses, permissions, receipts and audit metadata. Keep it out of public artifacts. Only status metadata reaches the room timeline. A sender-controlled message has no authority to modify a goal or approve work.

## Reproduce the verification

```sh
go test -count=1 -v ./internal/studiocomms
go vet ./internal/studiocomms
```

The suite uses generated credentials, simulated signed webhooks, loopback provider handlers and synthetic identities. It checks recipient and role boundaries, private inbound routing, approvals, rates, revocation, duplicate suppression, interrupted requests and uncertain-receipt recovery. It does not send email, send SMS, place calls or verify a real account's ability to deliver.

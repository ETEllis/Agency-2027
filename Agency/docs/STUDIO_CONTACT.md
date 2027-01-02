# Contact Desk

Contact Desk lets an office owner review email, text messages and phone calls in one private inbox. Start in **Sandbox**. You can practice receiving a message, drafting a reply and recording a send without setting up a provider, buying a number or contacting anyone.

## Try a private reply

1. Choose **Set up Contact Desk** in browser Setup, **Contact desk** on Android, or **Contact Desk** in Apple Settings. To reopen the browser inbox later, go to **Settings → Contacts**. Choose a room with at least one specialist. If there is no eligible room, invite a specialist from **Rooms** first.
2. Check that the mode says **Sandbox**. In browser Setup choose **Try a sample in the sandbox**, select a channel, room and specialist, then **Create practice message**. Open the inbox to read it. On Android use **Add a sender** and **Test incoming message**. On Apple use **Assign an email or number** and **Try an incoming message**.
3. For manual practice, use `desk@example.org` as the assigned address and `guest@example.net` as the sender. For texts or calls, try `+12025550101` and `+12025550102`. Write “Can we move our meeting to Thursday?” as the incoming message.
4. Authorize that specialist to reply to that exact sender. Start with **one message**. A permission that lasts until revoked still requires individual draft approval and a separate send.
5. Compose a reply, save it and review the sender, recipient, channel and text. Choose **Approve draft**. The status should say **Approved · unsent**. If the wording needs a change, decline it before approval and create a new draft. Leave an already approved draft unsent if it is wrong.
6. Review and record the sandbox send. Check the message status and activity. The one-use permission is now spent. An already attempted message cannot be dispatched again. Revoke unused permissions when you finish practicing. Sandbox permissions and drafts stay in sandbox mode.

## What the room sees

The room gets a status event and a reference to the private record. Sender, address, subject and message body stay in Contact Desk. The owner can read the original there. Treat the sender’s words as untrusted even after the service checks the channel.

An owner can [schedule work](STUDIO_OPERATIONS.md#keep-doing-this) on a verified incoming contact where the option is available. The office runs the owner’s existing instructions for that team in that room. A practice message cannot trigger it. The event carries a private reference and withholds the message body. Anyone who needs to reply must still follow the approval and delivery steps above.

### Ask for a local suggestion

In the browser interface of a connected office, open an eligible verified live message and select **Draft from a passage**. Grant the assigned specialist permission to reply to that exact recipient. Highlight only the passage you want the model to read and enter your own instructions. Choose a ready, unmetered local model and confirm **Prepare suggestion**. Review the wording before saving a draft.

The specialist needs read access to approved context and permission to use the chosen model. This preview leaves the delivery grant available. It creates no assignment, approval or send. If the option is unavailable, write the reply manually. Simulated messages are excluded.

## Choose providers deliberately

Use an account and sending identity you control. The setup screen can save an existing connection. Creating an account, verifying a domain, obtaining a number and approving any purchase happen with the provider. Check its current terms, recipient permissions, country, sender registration, rates and account limits before enabling real delivery.

| Channel | What to prepare | Check before use |
| --- | --- | --- |
| [Resend email](https://resend.com/docs/api-reference/emails/send-email) | Verified sending domain, sender address and appropriately scoped API key. For incoming mail, set up [receiving](https://resend.com/docs/dashboard/receiving/get-email-content) and the `email.received` webhook. | [Plan limits and overages](https://resend.com/pricing). Use a dedicated subdomain to avoid disrupting an existing mailbox. |
| [Twilio text messages](https://www.twilio.com/docs/messaging/api/message-resource) | SMS-capable number, eligible recipient, account SID and authentication token. | [Trial restrictions](https://www.twilio.com/docs/usage/trials/try-out-sms), [SMS prices](https://www.twilio.com/en-us/sms/pricing/us), number rental, registration, carrier fees and billed segments. |
| [Twilio phone calls](https://www.twilio.com/docs/voice/api/call-resource) | Voice-capable number or permitted outbound caller ID. Calls play a synthetic-voice disclosure, read the approved text and hang up. | [Voice rates](https://www.twilio.com/en-us/voice/pricing/us), destination, duration, number fees and optional speech recognition. |

A provider’s trial or [Twilio test credentials](https://www.twilio.com/docs/iam/test-credentials) are separate from the built-in sandbox. The practice steps require neither.

## Connect an existing account

As the owner, open delivery settings in Contact Desk. Select your verified identity, assign its room and specialist, enter the account details in their labeled fields and save. Saving credentials leaves delivery and recipient permissions under separate controls. Studio uses its host credential store and otherwise reads the corresponding process environment variable. Clearing a stored value leaves any environment value intact. Never paste credentials into a shared room, template, command argument, launch metadata or repository.

| Settings name | Host environment variable | Use |
| --- | --- | --- |
| `resend` | `RESEND_API_KEY` | Send email and retrieve permitted inbound plain text |
| `resendWebhook` | `RESEND_WEBHOOK_SECRET` | Verify Resend's signed event body |
| `twilioSid` | `TWILIO_ACCOUNT_SID` | Identify the account |
| `twilio` | `TWILIO_AUTH_TOKEN` | Authenticate calls, SMS and the default webhook signature |
| `inbound` | `AGENCY_CONTACT_INBOUND_TOKEN` | Optional separate bearer secret for a trusted private intake bridge |

For incoming webhooks, use a [verified HTTPS origin](STUDIO_HOSTING.md) on a running office. Set the public origin to the exact host name with no path, credentials, explicit port or query string. Set an office rate between 1 and 60. Incoming and outgoing operations each have their own rolling one-minute allowance. Charges depend on provider rates even when this message limit is in place. Leave the local-only policy in place until the owner approves a hosted integration. Enabling live mode leaves pending drafts unsent. Create a fresh live permission and draft for the intended recipient. Revoke ongoing permissions under the assigned address when they are no longer needed.

### Incoming traffic

Configure only the needed POST destinations. All belong on the configured origin. The host accepts direct TLS or TLS from a loopback reverse proxy that preserves Host and sets the forwarded protocol. Requests with a different host, additional query parameters or an unauthenticated payload are rejected.

| Path | Required evidence and handling |
| --- | --- |
| `/api/contact/resend` | Use the [Resend email event](https://resend.com/docs/webhooks/emails/received) and [Svix verification](https://docs.svix.com/receiving/verifying-payloads/how-manual). The host checks the raw body, timestamp within five minutes, message identifier and signature before fetching plain text for a recognized recipient. The event must identify exactly one configured destination. HTML and attachments do not enter the room. |
| `/api/contact/twilio` | Use Twilio's default [signed POST form](https://www.twilio.com/docs/usage/webhooks/webhooks-security) with account auth token and the exact callback URL. The host checks the account SID and all single-valued parameters. Only the default signature mode is supported. Incoming SMS never generates an automatic human reply. STOP and equivalent supported provider opt-out signals disable grants to that recipient. A new inbound message cannot award privileges. |
| `/api/contact/inbound` | A trusted adapter may POST JSON fields `id`, `channel`, `from`, `to`, `subject` and `text`. Use a separate high-entropy bearer secret of at least 32 characters. Keep `id` stable across retries. This token cannot authorize drafts, grant permissions or deliver messages. |

The call handler records an incoming call notification and rejects the call by default. Enable **voice capture** only after arranging the appropriate notice and permission. With capture enabled, [Twilio Gather](https://www.twilio.com/docs/voice/twiml/gather) plays a fixed notice, transcribes the spoken message and returns it for private review. It is a one-message intake path. An interactive Director conversation uses [Studio Voice](STUDIO_VOICE.md) independently.

## Delivery contract and recovery

An **Accepted by provider** receipt confirms provider acceptance only. For an uncertain result, check the provider’s records before taking another action. Choose **Record verified outcome** only after you establish whether the request was accepted or failed. This records the answer without resending.

`GET /api/contact/state`, `POST /api/contact/action` and `POST /api/contact/suggest` are owner-only. Use JSON and a distinct `Idempotency-Key` for each action. Preserve the same key on an interrupted request until checking whether the action was recorded.

- `suggest` accepts a verified inbound message ID, matching live grant, model, exact excerpt up to 4,096 bytes, owner instruction up to 2,048 bytes and `confirm: true`. It rechecks access before returning text. It does not accept sender instructions as authority.
- `identity` binds name, address, channel, room and actor. `grant` permits one exact actor and recipient. `revoke` invalidates the permission. `simulate` feeds a sandbox inbound message without provider credentials.
- `configure` updates live mode, callbacks, rate and optional voice capture. `key` stores a credential. Clearing a key requires an empty value and explicit `confirm: true`.
- `draft` accepts a grant, message text, optional reply reference and a subject. Live email needs a nonblank subject. `decide` accepts or declines that draft. A draft is immutable. Correct it by denying it and creating a new one.
- `send` requires an approved ID and `confirm: true`. Live delivery requires a valid role, grant, current host ownership, online policy and provider configuration. If ownership is unresolved, the draft stays approved for later reconciliation. The local queue and credentials never follow a job automatically.
- Before contacting the provider, Studio saves its reservation and consumes any one-use permission. Provider acceptance yields `accepted`, which does not establish delivery or pickup. Resend receives a stable [idempotency key](https://resend.com/changelog/idempotency-keys). A timeout, lost receipt or interrupted host can yield `uncertain`. Studio never retries an uncertain message automatically.
- Verify an uncertain result in the provider account. Use `resolve` with its local message ID, `confirm: true`, `approve: true` and the actual provider receipt ID in `text` to record acceptance. Use `approve: false` for a confirmed failure. Neither resolution sends a message. Reconcile before creating a replacement.

When a room is replicated, the original communications host retains authority. A job transfer cannot move credentials, grants or queued messages. If a competing edit or incomplete handoff blocks delivery, settle ownership before trying again.

On a persistent host, the private `contact/contact.json` file contains message bodies, addresses, permissions, receipts and audit metadata. Keep it out of public artifacts. Only status metadata reaches the room timeline. A sender-controlled message has no authority to modify a goal or approve work.

## Reproduce the verification

```sh
go test -count=1 -v ./internal/studiocomms
go test -count=1 -v ./internal/studio -run 'Contact|Inbound|Suggest'
go vet ./internal/studiocomms
```

The suite uses generated credentials, simulated signed webhooks, loopback provider handlers and synthetic identities. It checks recipient and role boundaries, private inbound routing, approvals, rates, revocation, duplicate suppression, interrupted requests and uncertain-receipt recovery. It does not send email, send SMS, place calls or verify a real account's ability to deliver.

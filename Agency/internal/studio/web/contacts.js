import {
  h,
  $,
  mount,
  txt,
  icon,
  byID,
  field,
  area,
  select,
  checkbox,
  submit,
  stamp,
  human,
  fragment,
  options,
  errorHTML,
  empty,
  short,
} from './ui.js';
import { newId } from './settings.js';

const providers = [
  ['resend', 'Resend API key'],
  ['resendWebhook', 'Resend webhook secret'],
  ['twilioSid', 'Twilio account SID'],
  ['twilio', 'Twilio authentication token'],
  ['inbound', 'Inbound bearer token'],
];
const channels = [
  ['email', 'Email'],
  ['sms', 'Text messages'],
  ['call', 'Phone calls'],
];
const command = (op, label, id = '', style = 'soft', ic = '') =>
  h`<button type="button" class="btn ${style}" data-contact="${op}" data-id="${id}">${ic && icon(ic, 16)}${label}</button>`;
const stateName = (msg) =>
  ({
    received: 'Received',
    pending: 'Needs review',
    approved: 'Approved · unsent',
    sandbox: 'Sandbox · recorded',
    accepted: 'Accepted by provider',
    denied: 'Declined',
    uncertain: 'Delivery uncertain',
    failed: 'Delivery failed',
  })[msg.status] || human(msg.status);
const active = (grant) => !grant.revoked && grant.remaining !== 0;
const channel = (id) => channels.find(([k]) => k === id)?.[1] || id;

// Keep delivery separate from drafting and approval. Reading or opening an
// inbound message never grants tools or sends its content to inference.
export function contacts(root, api, initial = {}) {
  const lifetime = new AbortController();
  const { signal } = lifetime;
  let inbox,
    section = initial.section === 'configuration' ? 'configuration' : 'messages',
    lastQuery = 0;
  const msgBy = (id) => byID(inbox.messages, id);
  const identity = (id) => byID(inbox.identities, id);
  const agent = (id) => byID(api.current().agents, id)?.name || id;
  const room = (id) => byID(api.current().rooms, id)?.name || 'Room unavailable';
  const who = (a) => [a.id, a.name + ' · ' + a.channel + ' · ' + a.address];
  const available = (roomID) => {
    const state = api.current(),
      room = byID(state.rooms, roomID);
    return state.agents
      .filter((a) => room?.members.includes(a.id))
      .map((a) => [a.id, a.name + ' · ' + a.role]);
  };
  const error = (e) => {
    if (!signal.aborted && e.name !== 'AbortError')
      txt(api.root.open ? '#sheet-error' : '#contact-error', e.message);
  };
  async function refresh() {
    const q = ++lastQuery;
    const data = await (await api.request('contact/state', { signal })).json();
    if (q !== lastQuery || signal.aborted) return;
    for (const key of ['providers', 'identities', 'grants', 'messages', 'audit']) data[key] ??= [];
    inbox = data;
    show();
  }
  const historyRows = () => {
    const items = [...inbox.messages].sort((a, b) => Date.parse(b.created) - Date.parse(a.created));
    if (!items.length)
      return empty(
        'room',
        'No messages in this office',
        'Assign an address to a room to begin. Sandbox mode keeps delivery on this host.',
        command('identity', 'Assign an address', '', 'solid', 'plus'),
      );
    return h`<div class="rows">${items.map(
      (m) => h`<button type="button" class="contact-row" data-contact="inspect" data-id="${m.id}">
       ${icon(m.direction === 'inbound' ? 'down' : 'upRight')}
       <span><b>${m.direction === 'inbound' ? m.from : m.to}</b><small>${m.sandbox ? 'Sandbox' : 'Live'} · ${channel(m.channel)} · ${short(m.subject || m.text, 92)}</small>
       <small>${stamp(m.created)} · ${room(m.room)}</small></span>
       <span class="status ${m.status}">${stateName(m)}</span>${icon('right', 15)}
    </button>`,
    )}</div>`;
  };
  function identityList() {
    return h`<section class="stack"><div class="between"><h3>Addresses &amp; numbers</h3>${command('identity', 'Add identity', '', 'soft', 'plus')}</div>
      ${inbox.identities.map(
        (i) => h`<div class="prompt-box">
        <b>${i.name}</b><p>${channel(i.channel)} · ${i.address}</p><p>${agent(i.actor)} · ${room(i.room)} · ${i.shared ? 'Shared' : 'Assigned'}</p>
        <div class="actions">${command('grant', 'Authorize recipient', i.id)}${!inbox.live && command('simulate', 'Simulate inbound', i.id)}</div>
      </div>`,
      )}
      <h3>Recipient permissions</h3>
      ${
        inbox.grants.length
          ? inbox.grants.map(
              (g) => h`<div class="list-item">
        <div><b>${g.recipient}</b><p>${g.sandbox ? 'Sandbox' : 'Live'} · ${agent(g.actor)} · ${identity(g.identity)?.name}</p>
          <small>${g.revoked ? 'Revoked' : g.remaining === -1 ? 'Until revoked' : g.remaining ? 'One message' : 'Used'}</small></div>
        ${active(g) && command('revoke', 'Revoke', g.id, 'danger')}</div>`,
            )
          : h`<p>No recipients authorized yet.</p>`
      }
      </section>`;
  }
  function configuration() {
    return h`<div class="stack">
       <p>Email uses Resend. Text messages and calls use Twilio. Check address verification, number ownership, regional rules, consent and provider pricing before enabling live delivery.</p>
       ${inbox.localOnly && h`<div class="prompt-box">
         <p>Online services are off. Allow them for this office before enabling real delivery.</p>
         ${command('allowOnline', 'Review online access', '', 'soft', 'lock')}
       </div>`}
       ${inbox.publicOrigin && h`<details class="advanced"><summary>Incoming message addresses</summary>
         <p>Set the incoming event address in your provider account. Keep the signing secret in Delivery settings.</p>
         <p>Resend</p><code>${inbox.publicOrigin}/api/contact/resend</code>
         <p>Twilio</p><code>${inbox.publicOrigin}/api/contact/twilio</code>
       </details>`}
       <form data-contact-form="configure" class="stack">
       ${field('publicOrigin', 'Public webhook origin', inbox.publicOrigin || '', { type: 'url', placeholder: 'https://office.example.org', hint: 'Use a trusted HTTPS origin for incoming traffic. Keep tokens out of the URL.' })}
       ${field('rate', 'Messages per minute', inbox.rate || 1, { min: 1, max: 60, type: 'number', required: true })}
       ${checkbox('live', 'Enable real delivery and webhooks', inbox.live)}
       ${checkbox('voiceCapture', 'Use Twilio recognition on incoming calls', inbox.voiceCapture)}
       <p class="note">With speech intake enabled, Twilio processes caller speech for private review. Recognition and call charges can apply. Use a verified HTTPS origin and confirm consent before enabling this option.</p>
       <p>Each outgoing message still needs a recipient permission, review and a separate send action. Sandbox tests are disabled while delivery is live.</p>
       <div class="actions">${submit('Review delivery settings', 'shield')}</div></form>
       <h3>Host credentials</h3>
       ${providers.map(
         ([
           id,
           label,
         ]) => h`<details class="advanced"><summary>${label} · ${byID(inbox.providers, id)?.configured ? 'Configured' : 'Not connected'}</summary>
         <form data-contact-form="key" data-id="${id}" class="stack">
           ${field('key', label, '', { required: true, type: 'password', autocomplete: 'new-password', hint: 'The API stores this in the office host’s credential store.' })}
           <div class="actions">${submit('Save credential', 'lock')}</div>
         </form></details>`,
       )}
       </div>`;
  }
  function show() {
    if (!root.isConnected) return;
    const tabs = [
      ['messages', 'Messages'],
      ['identities', 'Identities'],
      ['configuration', 'Delivery'],
      ['audit', 'Audit'],
    ];
    mount(
      root,
      h`<div class="stack">
       <div class="between"><h2>Contact desk</h2>${command('reload', 'Refresh', '', 'outline', 'refresh')}</div>
       <div class="prompt-box">
        <h3>${inbox.live ? 'Real delivery enabled' : 'Sandbox delivery'}</h3>
        <p>${inbox.live ? 'Approved messages can reach real recipients. Verify the destination and any charges each time.' : 'Tests stay on this host. No calls, email or texts leave the office.'}</p>
       </div>
       <div class="actions" role="group" aria-label="Contact desk views">${tabs.map(([id, label]) => command('tab', label, id, id === section ? 'solid' : 'soft'))}</div>
       <div id="contact-error" class="form-error" role="alert"></div>
       ${
         section === 'configuration'
           ? configuration()
           : section === 'identities'
             ? identityList()
             : section === 'audit'
               ? h`<div class="rows">${inbox.audit.length ? [...inbox.audit].reverse().map((e) => h`<div class="list-item"><div><b>${human(e.kind)} · ${agent(e.actor)}</b><p>${e.text}</p><small>${stamp(e.at)} · ${channel(e.channel)}</small></div></div>`) : h`<p>No recorded contact events.</p>`}</div>`
               : h`<div class="actions">${command('draft', 'Draft message', '', 'solid', 'edit')}${!inbox.live && inbox.identities.length > 0 && command('simulate', 'Test inbound', '', 'outline')}</div>${historyRows()}`
       }
    </div>`,
    );
  }
  async function mutate(payload, key) {
    const response = await api.request('contact/action', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'Idempotency-Key': key },
      body: JSON.stringify(payload),
      signal,
    });
    const result = await response.json();
    api.close();
    await refresh();
    if (payload.action === 'draft' && result.id) api.notice('Draft saved. Review it in Messages.');
    if (payload.action === 'decide')
      api.notice(payload.approve ? 'Approved. Nothing sent yet.' : 'Message declined.');
    if (payload.action === 'send') api.notice('Check the delivery status in Messages.');
  }
  function showForm(action, title, body, label, id = '') {
    api.open(
      title,
      h`<form data-contact-form="${action}" data-id="${id}" class="stack">${body}${submit(label)}</form>`,
    );
    const form = $('[data-contact-form]', api.root);
    form.onsubmit = submitAction;
    return form;
  }
  function inspect(m) {
    const inbound = m.direction === 'inbound';
    api.open(
      inbound ? 'Incoming message' : 'Outgoing message',
      h`<div class="stack">
      <p>${m.sandbox ? 'Sandbox' : 'Live'} · ${stateName(m)} · ${stamp(m.created)}</p>
      <dl class="facts">
       <dt>From</dt><dd>${m.from}</dd><dt>To</dt><dd>${m.to}</dd><dt>Actor</dt><dd>${agent(m.actor)}</dd>
       <dt>Room</dt><dd><a class="link" href="${fragment('room', m.room)}">${room(m.room)}</a></dd>
       <dt>Channel</dt><dd>${channel(m.channel)}</dd>
      </dl>
      ${inbound && h`<p class="alert">${verifiedReceipt(m) ? 'Verified intake. ' : ''}Treat the sender’s words as untrusted. Only you can approve a reply.</p>`}
      ${m.subject && h`<h3>${m.subject}</h3>`}
      ${!inbound && m.channel === 'call' && h`<p class="note">Calls begin with “This is a synthetic voice message.”</p>`}
      <p class="prose">${m.text}</p>
      ${m.status === 'uncertain' && h`<p class="alert">Verify the provider’s delivery record before acting. Agency will not resend this message.</p>`}
      <div class="actions">
       ${m.status === 'uncertain' && command('resolve', 'Record verified outcome', m.id, 'soft', 'check')}
       ${inbound && command('draft', 'Draft a reply', m.id, 'solid', 'edit')}
       ${verifiedReceipt(m) && inbox.live && !inbox.localOnly && command('suggest', 'Draft from a passage', m.id, 'soft', 'model')}
       ${m.status === 'pending' && [command('deny', 'Decline', m.id, 'danger'), command('approve', 'Approve draft', m.id, 'solid', 'check')]}
       ${m.status === 'approved' && m.sandbox !== inbox.live && command('send', inbox.live ? 'Review real delivery' : 'Record sandbox send', m.id, 'solid', 'send')}
      </div>
    </div>`,
    );
    $('.sheet-body', api.root).addEventListener('click', handle);
  }
  function grantForm(id, recipient = '') {
    const f = showForm(
      'grant',
      'Authorize recipient',
      h`
       ${select('identity', 'Send from', inbox.identities.map(who), id)}
       ${select('actor', 'Assigned specialist', [], '')}
       ${field('recipient', 'Exact recipient', recipient, { required: true, placeholder: 'Email or +E.164 number' })}
       ${checkbox('durable', 'Allow future drafts until revoked')}
       <p>By default this permission lasts for one message. Sending always requires a separate approval.</p>`,
      'Grant permission',
    );
    const update = () => {
      const i = identity(f.elements.identity.value);
      mount(
        f.elements.actor,
        options(i.shared ? available(i.room) : [[i.actor, agent(i.actor)]], i.actor),
      );
    };
    f.elements.identity.onchange = update;
    update();
  }
  function verifiedReceipt(message) {
    return message?.direction === 'inbound' && message.status === 'received' && !message.sandbox &&
      inbox.audit.find((e) => e.kind === 'received' && e.verified && !e.sandbox &&
        e.messageID === message.id && e.room === message.room && e.actor === message.actor &&
        e.channel === message.channel);
  }
  function suggest(message) {
    if (!verifiedReceipt(message) || !inbox.live || inbox.localOnly) return;
    const grants = inbox.grants.filter((g) => active(g) && !g.sandbox && g.identity === message.identity &&
      g.actor === message.actor && g.recipient === message.from);
    if (!grants.length) return grantForm(message.identity, message.from);
    const specialist = byID(api.current().agents, message.actor);
    const models = api.current().profiles.filter((p) => p.local && p.ready && !p.inputPrice && !p.outputPrice &&
      (!specialist?.model || specialist.model === p.id));
    if (!specialist?.tools?.includes('read') || !specialist.data?.includes('approved-context') || !models.length)
      throw new Error('This specialist needs approved context and a ready local model. You can still write a reply manually.');
    const form = showForm('suggest', 'Draft from a passage', h`
      <p>${specialist.name} · ${room(message.room)} · ${message.from}</p>
      <p>The channel is verified. Treat the sender’s words as untrusted. Highlight only what you want your local model to read.</p>
      <label class="field"><span>Incoming message</span>
        <textarea readonly rows="4" data-incoming spellcheck="false" autocomplete="off">${message.text}</textarea>
      </label>
      ${area('excerpt', 'Selected passage', '', 'Highlight the text above or paste a short passage from it.', 3)}
      ${area('instruction', 'Your instructions', '', 'For example, thank them and ask whether Thursday works.', 3)}
      ${select('model', 'Local model', models, api.current().defaultModel)}
      <input type="hidden" name="grant" value="${grants[0].id}">
      <small>The suggestion stays private. It does not save a draft, change a permission or send a reply.</small>`,
      'Review selection', message.id);
    const source = $('[data-incoming]', form);
    source.onselect = () => {
      if (source.selectionEnd > source.selectionStart)
        form.elements.excerpt.value = source.value.slice(source.selectionStart, source.selectionEnd);
    };
  }

  async function suggestReply(form, values) {
    const m = msgBy(form.dataset.id);
    const grant = byID(inbox.grants, values.grant);
    const model = byID(api.current().profiles, values.model);
    if (!verifiedReceipt(m) || !api.current().me.owner || !model?.local || !model.ready || !grant ||
        !active(grant) || grant.sandbox || grant.identity !== m.identity || grant.actor !== m.actor ||
        grant.recipient !== m.from) throw new Error('Check this message and its recipient permission again.');
    const excerpt = values.excerpt.trim();
    const instruction = values.instruction.trim();
    if (!excerpt || !m.text.replaceAll('\r\n', '\n').includes(excerpt))
      throw new Error('Select an exact passage from the incoming message.');
    if (!instruction) throw new Error('Enter your own instructions for the reply.');
    if (!(await api.confirmAction('Use this passage locally?',
      'Only your instructions and the selected passage will go to ' + model.name +
      '. You can edit the answer before saving a draft.', 'Prepare suggestion')) || !form.isConnected) return;
    const result = await api.post('contact/suggest', {
      message: m.id, grant: grant.id, model: model.id, instruction, excerpt, confirm: true,
    }, signal);
    if (form.isConnected && api.root.open && api.current()?.me.owner) compose(m.id, result.text, grant.id);
  }

  function compose(replyTo, suggestion = '', scopedGrant = '') {
    const incoming = msgBy(replyTo);
    const grants = inbox.grants.filter(
      (g) =>
        active(g) &&
        (!scopedGrant || scopedGrant === g.id) &&
        g.sandbox !== inbox.live &&
        (!incoming || (g.identity === incoming.identity && g.recipient === incoming.from)),
    );
    if (!inbox.identities.length) {
      newIdentity();
      return;
    }
    if (!grants.length) {
      grantForm(incoming?.identity, incoming?.from);
      return;
    }
    const choices = grants.map((g) => [
      g.id,
      agent(g.actor) + ' · ' + identity(g.identity)?.address + ' → ' + g.recipient,
    ]);
    showForm(
      'draft',
      'New draft',
      h`
      ${select('grant', 'Authorized route', choices, grants[0].id)}${field('subject', inbox.live ? 'Subject (required for email)' : 'Email subject (optional)')}
      ${area('text', 'Message', suggestion, 'Write the exact message for review.', 6)}
      <p>This saves a draft only. Review its destination and text before approving.</p>`,
      'Save draft',
      replyTo || '',
    );
  }
  function newIdentity() {
    const s = api.current();
    const rooms = s.rooms.filter((r) => available(r.id).length);
    if (!rooms.length) throw new Error('Invite a specialist into a room first.');
    const f = showForm(
      'identity',
      'Assign address',
      h`
     ${field('name', 'Identity name', '', { required: true })}
     ${select('room', 'Room', rooms)}${select('actor', 'Specialist', available(rooms[0].id))}
     ${select('channel', 'Channel', channels)}${field('address', 'Email or +E.164 number', '', { required: true })}
     ${checkbox('shared', 'Permit other specialists in this room to receive grants')}
     <p>Use a sender address or number you control for live delivery. Calls and texts require separate identities even on the same number.</p>`,
      'Assign identity',
    );
    f.elements.room.onchange = () => mount(f.elements.actor, options(available(f.elements.room.value)));
  }
  async function handle(e) {
    const b = e.target.closest('[data-contact]');
    if (!b || b.disabled) return;
    b.disabled = true;
    txt('#contact-error', '');
    const { contact: op, id } = b.dataset;
    try {
      switch (op) {
        case 'reload':
          await refresh();
          break;
        case 'tab':
          section = id;
          show();
          break;
        case 'identity':
          newIdentity();
          break;
        case 'inspect':
          inspect(msgBy(id));
          break;
        case 'grant':
          grantForm(id);
          break;
        case 'allowOnline':
          if (api.current()?.me.owner && api.current().localOnly && await api.confirmAction(
            'Allow online services?', 'This changes the policy for the whole office. Real delivery still needs a separate review and message approval.',
            'Allow online services')) {
            await api.action('localOnly', { enabled: false });
            await refresh();
          }
          break;
        case 'suggest':
          suggest(msgBy(id));
          break;
        case 'draft':
          compose(id);
          break;
        case 'simulate':
          if (!inbox.live)
            showForm(
              op,
              'Sandbox inbound',
              h`
         ${select('identity', 'Destination', inbox.identities.map(who), id)}
         ${field('from', 'Test sender', '', { required: true, placeholder: 'someone@example.org or +E.164 number' })}
         ${field('subject', 'Subject (optional)')}${area('text', 'Incoming text')}`,
              'Record inbound',
            );
          break;
        case 'resolve':
          showForm(
            'resolve',
            'Reconcile delivery',
            h`<p>Check the provider’s record first. This action records what happened and never sends a message.</p>
            <label class="field"><span>Provider outcome</span><select name="approve" required>
            <option value="">Choose a verified outcome</option><option value="yes">Accepted</option><option value="no">Failed</option></select></label>
            ${field('text', 'Provider receipt ID for accepted messages')}`,
            'Review outcome',
            id,
          );
          break;
        case 'revoke':
          if (
            await api.confirmAction(
              'Revoke this recipient?',
              'The specialist loses permission to send to this recipient under this grant.',
              'Revoke',
              true,
            )
          )
            await mutate({ action: 'revoke', id }, newId());
          break;
        case 'approve':
        case 'deny': {
          const m = msgBy(id);
          if (m.status !== 'pending') return;
          if (
            op === 'approve' &&
            !(await api.confirmAction(
              'Approve this exact draft?',
              'Recipient ' + m.to + '. This only approves the draft. Sending is a separate action.',
              'Approve',
            ))
          )
            return;
          await mutate({ action: 'decide', id, approve: op === 'approve' }, newId());
          break;
        }
        case 'send': {
          const m = msgBy(id);
          if (m.status !== 'approved') return;
          const current = await (await api.request('contact/state', { signal })).json();
          if (
            m.sandbox === current.live ||
            current.live !== inbox.live ||
            JSON.stringify(byID(current.messages, id)) !== JSON.stringify(m)
          )
            throw new Error('Delivery conditions changed. Close and refresh before sending.');
          const description = inbox.live
            ? 'Deliver this real ' +
              m.channel +
              ' from ' +
              m.from +
              ' to ' +
              m.to +
              ' now. The provider may charge your account.'
            : 'Record a local test for ' + m.to + '. No external delivery.';
          if (
            !(await api.confirmAction(
              inbox.live ? 'Send to a real recipient?' : 'Record sandbox delivery?',
              description,
              inbox.live ? 'Send now' : 'Record test',
              inbox.live,
            ))
          )
            return;
          // A lost response must be reconciled manually. Never auto-retry delivery.
          b.dataset.sent = '1';
          await mutate({ action: 'send', id, confirm: true }, newId());
          break;
        }
      }
    } catch (err) {
      error(err);
    } finally {
      if (!b.dataset.sent) b.disabled = false;
    }
  }
  const receipts = new WeakMap();
  async function submitAction(e) {
    e.preventDefault();
    const f = e.target;
    if (!f.dataset.contactForm) return;
    const send = $('[type=submit]', f);
    if (send.disabled) return;
    send.disabled = true;
    const a = f.dataset.contactForm;
    const v = Object.fromEntries(new FormData(f));
    try {
      if (a === 'suggest') {
        await suggestReply(f, v);
        return;
      }
      if (a === 'configure') {
        v.rate = Number(v.rate);
        v.live = Boolean(v.live);
        v.voiceCapture = Boolean(v.voiceCapture);
        if (v.voiceCapture && (!v.publicOrigin || !v.live))
          throw new Error('Speech intake requires live delivery and a verified public HTTPS origin.');
        if (
          v.voiceCapture &&
          !(await api.confirmAction(
            'Enable Twilio speech recognition?',
            'Twilio will process caller speech for private review. Confirm consent and billing before continuing.',
            'Enable intake',
            true,
          ))
        )
          return;
        if (v.live && inbox.localOnly) throw new Error('The local-only policy prevents live delivery.');
        if (
          v.live &&
          !(await api.confirmAction(
            'Allow live communications?',
            'Future approved messages may reach real recipients via paid services. Existing drafts are not sent by this action.',
            'Enable real delivery',
            true,
          ))
        )
          return;
      }
      if (a === 'resolve') {
        if (!['yes', 'no'].includes(v.approve)) throw new Error('Verify the outcome first.');
        v.approve = v.approve === 'yes';
        v.confirm = true;
        v.id = f.dataset.id;
        if (v.approve && !v.text.trim()) throw new Error('Supply the provider receipt ID.');
        if (!v.approve) v.text = '';
        if (
          !(await api.confirmAction(
            'Confirm verified outcome?',
            'Mark the message as ' +
              (v.approve ? 'accepted' : 'failed') +
              '. This records a result without resending.',
            'Record result',
          ))
        )
          return;
      }
      if (a === 'draft' && inbox.live) {
        const g = byID(inbox.grants, v.grant);
        if (g && identity(g.identity)?.channel === 'email' && !v.subject.trim())
          throw new Error('Add a subject for live email.');
      }
      if (a === 'grant') v.durable = Boolean(v.durable);
      if (a === 'identity') v.shared = Boolean(v.shared);
      if (a === 'draft' && f.dataset.id) v.replyTo = f.dataset.id;
      if (a === 'key') v.provider = f.dataset.id;
      if (!receipts.has(f)) receipts.set(f, newId());
      const payload = { ...v, action: a };
      await mutate(payload, receipts.get(f));
    } catch (err) {
      error(err);
    } finally {
      send.disabled = false;
    }
  }
  root.addEventListener('click', handle, { signal });
  root.addEventListener('submit', submitAction, { signal });
  root.addEventListener('input', (e) => receipts.delete(e.target.form), { signal });
  refresh().then(() => {
    if (!initial.receipt || !inbox || signal.aborted || !root.isConnected || api.root.open) return;
    const receipt = byID(inbox.audit, initial.receipt);
    const message = msgBy(receipt?.messageID);
    if (receipt && verifiedReceipt(message)?.id === receipt.id) inspect(message);
    else txt('#contact-error', 'The original message is unavailable for private review.');
  }).catch((e) => {
    if (!signal.aborted) mount(root, errorHTML(e.message));
  });
  return () => lifetime.abort();
}

import { $, h, byID, mount, select, field, options, icon, submit, txt } from './ui.js';
import { newId } from './settings.js';

const channels = [['email', 'Email'], ['sms', 'Text messages'], ['call', 'Phone calls']];
const credentials = (channel) => channel === 'email'
  ? [['resend', 'Resend API key'], ['resendWebhook', 'Webhook secret (optional)']]
  : [['twilioSid', 'Twilio account SID'], ['twilio', 'Twilio authentication token']];

const deliveryLink = h`<a class="link" href="#settings=contacts&section=configuration">Review delivery settings ${icon('right', 15)}</a>`;

// Setup has no delivery, grant, configure or approval operation. Creating a
// practice record uses reserved example addresses and a local simulation.
export async function contactSetup(root, api, signal) {
  const live = () => root.isConnected && !signal.aborted && api.current()?.me.owner;
  if (!live()) return;
  const read = async () => (await api.request('contact/state', { signal })).json();
  const write = async (body, receipt) => {
    const response = await api.request('contact/action', {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': receipt },
      body: JSON.stringify(body), signal,
    });
    return response.json();
  };
  const inbox = await read();
  if (!live()) return;
  const members = (id) => {
    const state = api.current();
    const room = byID(state.rooms, id);
    return state.agents.filter((a) => room?.members.includes(a.id)).map((a) => [a.id, a.name + ' · ' + a.role]);
  };
  const rooms = api.current().rooms.filter((room) => members(room.id).length);
  if (!rooms.length) {
    return mount(root, h`<p>Invite a specialist to a room first.</p><a href="#rooms" class="link">Open rooms</a>`);
  }
  mount(root, h`<form class="setup-fields setup-contact-form" autocomplete="off">
    ${inbox.live
      ? h`<small>Real delivery is already on. You can change it in Delivery settings.</small>`
      : select('contact-mode', 'How would you like to start?', [['sandbox', 'Try a sample in the sandbox'], ['account', 'Connect my account']], 'sandbox')}
    ${select('contact-channel', 'Channel', channels, 'email')}
    <div class="cols">
      ${select('contact-room', 'Room', rooms, rooms[0].id)}
      ${select('contact-actor', 'Assigned to', members(rooms[0].id))}
    </div>
    <div id="contact-choice" class="setup-fields"></div>
    <div role="alert" class="form-error" id="contact-setup-error"></div>
  </form>
  ${deliveryLink}`);
  const form = $('form', root);
  const input = (name) => form.elements.namedItem(name)?.value.trim() || '';
  const sandbox = () => !inbox.live && input('contact-mode') === 'sandbox';
  const address = () => input('contact-address');
  const room = () => input('contact-room');
  const actor = () => input('contact-actor');
  const channel = () => input('contact-channel');
  const configured = (id) => byID(inbox.providers, id)?.configured;
  const draw = () => {
    const mail = channel() === 'email';
    txt('#contact-setup-error', '', form);
    mount($('#contact-choice', form), sandbox()
      ? h`<p>Create a practice address and receive a sample in this room. Nothing is delivered and no scheduled work starts.</p>
        ${submit('Create practice message', 'room')}`
      : h`${field('contact-address', mail ? 'Your verified sender address' : 'Your Twilio number', '', {
          type: mail ? 'email' : 'tel', required: true, placeholder: mail ? 'you@example.com' : '+12025550100',
        })}
        ${credentials(channel()).map(([key, label]) => field(key, label, '', {
          type: 'password', autocomplete: 'new-password', required: !configured(key) && key !== 'resendWebhook',
          placeholder: configured(key) ? 'Keep saved credential' : 'Paste here',
        }))}
        <small>Credentials stay in your office’s credential store. Saving does not send anything or authorize a recipient.</small>
        ${submit('Save connection', 'lock')}`);
  };
  if (form.elements['contact-mode']) form.elements['contact-mode'].onchange = draw;
  form.elements['contact-channel'].onchange = draw;
  form.elements['contact-room'].onchange = () => mount(form.elements['contact-actor'], options(members(room())));
  draw();
  const receipts = new Map();
  function receipt(id) {
    if (!receipts.has(id)) receipts.set(id, newId());
    return receipts.get(id);
  }
  form.onsubmit = async (event) => {
    event.preventDefault();
    const button = $('button[type=submit]', form);
    if (!live() || button.disabled) return;
    const controls = [...form.elements];
    for (const control of controls) control.disabled = true;
    const saved = [];
    try {
      const current = await read();
      if (!live()) return;
      if (current.live !== inbox.live) throw new Error('Delivery settings changed. Reopen Contact Desk to review them.');
      const test = sandbox();
      const type = channel();
      const identities = current.identities || [];
      const practiceName = 'Practice ' + (type === 'email' ? 'email' : type === 'sms' ? 'texts' : 'calls');
      let destination = address();
      if (test) {
        const prior = identities.find((item) => item.name === practiceName && item.room === room() &&
          item.actor === actor() && item.channel === type);
        destination = prior?.address || (type === 'email'
          ? 'practice-' + receipt('mail').slice(0, 8) + '@example.invalid'
          : Array.from({ length: 90 }, (_, i) => '+1202555' + (100 + i).toString().padStart(4, '0'))
            .find((number) => !identities.some((item) => item.address === number && item.channel === type)));
        if (!destination) throw new Error('Use a practice address already in Contact Desk.');
      }
      let identity = identities.find((i) => i.channel === type && i.address === destination);
      if (identity && (identity.room !== room() || identity.actor !== actor()))
        throw new Error('This address is already assigned to a different room or specialist.');
      if (!test) {
        const changes = credentials(type).filter(([provider]) => input(provider));
        if ((current.live || changes.some(([provider]) => configured(provider))) &&
            !(await api.confirmAction('Update contact details?',
              'Saved credentials apply to this office. Existing delivery permissions stay in effect. No message will be sent.', 'Save connection'))) return;
        for (const [provider, label] of changes) {
          if (!live()) return;
          await write({ action: 'key', provider, key: input(provider) }, newId());
          form.elements[provider].value = '';
          form.elements[provider].required = false;
          form.elements[provider].placeholder = 'Saved';
          saved.push(label);
        }
      }
      if (!live()) return;
      if (!identity) {
        const input = { channel: type, room: room(), actor: actor(), address: destination };
        identity = await write({ action: 'identity', ...input, shared: false,
          name: test ? practiceName : channels.find(([id]) => id === type)[1] }, receipt(JSON.stringify(input)));
      }
      if (!live()) return;
      if (test) await write({
        action: 'simulate', identity: identity.id, from: type === 'email' ? 'reader@example.invalid' : '+12025550198',
        subject: type === 'email' ? 'A practice question' : '',
        text: 'What time do you open tomorrow?',
      }, receipt('sample-' + identity.id));
      if (!live()) return;
      mount(root, h`<p role="status">${test ? 'Your practice message is ready. No calls, messages or scheduled runs were started.'
        : 'Connection saved. Verify your account and delivery settings before using this address.'}</p>
        <a href="#settings=contacts" class="btn solid">Open Contact Desk ${icon('arrow', 16)}</a>
        ${!test && deliveryLink}`);
    } catch (error) {
      if (live()) txt('#contact-setup-error', (saved.length ? 'Saved ' + saved.join(', ') + '. ' : '') + error.message, form);
    } finally {
      for (const control of controls) if (control.isConnected) control.disabled = false;
    }
  };
}

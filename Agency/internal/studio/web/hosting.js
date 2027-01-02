import { h, $, mount, icon, select, field, byID, errorHTML } from './ui.js';

function externalLink(value, label, style = 'link') {
  try {
    const url = new URL(value);
    if (url.protocol === 'https:' && !url.username && !url.password)
      return h`<a class="${style}" href="${url.href}" target="_blank" rel="noopener noreferrer"
        referrerpolicy="no-referrer">${label} ${icon('upRight', 15)}</a>`;
  } catch {
    // An older office may have comparison data without a console link.
  }
  return '';
}

const button = (name, label, symbol = 'arrow', style = 'soft') =>
  h`<button type="button" class="btn ${style}" data-host="${name}">${icon(symbol, 17)}${label}</button>`;
const plans = ['aws', 'gcp', 'oracle', 'vps'];
const names = {
  aws: 'Amazon Web Services',
  gcp: 'Google Cloud',
  oracle: 'Oracle Cloud',
  vps: 'My own server',
};

function planDetails(plan, catalog) {
  return h`<details class="host-more"><summary>Costs, limits and setup details</summary>
    <div class="stack">
      <p>${plan.terms}</p>
      <strong>${plan.shape}</strong>
      <p>${plan.regions?.join(' · ')}</p>
      <ul>${plan.limits?.map((item) => h`<li>${item}</li>`)}</ul>
      <details><summary>Manual setup</summary>
        <p>From the Agency repository, run this command to see the plan.</p>
        <pre class="document">deploy/studio/agency-host plan ${plan.id}</pre>
        <ol>${plan.steps?.map((step) => h`<li>${step}</li>`)}</ol>
      </details>
      <p>Reference terms checked ${catalog.verified}. Prices in ${catalog.currency}.</p>
      <div class="actions">${(plan.sources || [plan.source]).map((url, i) => externalLink(url, 'Source ' + (i + 1)))}</div>
      <details><summary>Stop and remove</summary><p>${plan.cleanup}</p></details>
    </div>
  </details>`;
}

// Setup and Settings use the same owner-only flow. Preparing the script does
// not create a server. The user reviews the quote in their provider's console.
export function hosting(el, api, initial = '') {
  if (!el?.isConnected) return;
  const owner = api.current()?.me.owner;
  if (!owner) return mount(el, h`<p>Ask the office owner to manage remote access.</p>`);
  const active = () => el.isConnected && api.current()?.me.owner;
  let view = '';
  let catalog;
  let generation = 0;
  const link = () => h`<div class="host-link">
    <p>Create a private, one-use invitation for another device you own. It grants full control of this office.</p>
    ${button('invite', 'Link my office', 'phone')}
  </div>`;
  function show(next) {
    view = next;
    generation++;
    mount(
      el,
      h`<section class="stack hosting-guide">
      <div class="host-intro">
        <h2 tabindex="-1">Keep working while I’m away</h2>
        <p>Reach this office from another device, or use a separate computer that stays on.</p>
      </div>
      <div class="host-modes">
        <button type="button" data-host="network" aria-pressed="${String(view === 'network')}">
          ${icon('shield', 19)}<span>Private network</span>
        </button>
        <button type="button" data-host="always" aria-pressed="${String(view === 'always')}">
          ${icon('clock', 19)}<span>Always-on office</span>
        </button>
      </div>
      <div id="hosting-step" class="stack"></div>
      <div role="alert" id="hosting-error"></div>
    </section>`,
    );
    if (view === 'network') return network();
    if (view === 'always') return providers();
    mount(
      $('#hosting-step', el),
      h`<p>A private network lets you reach this computer while it’s awake. Choose an always-on office to run work while this device sleeps.</p>${link()}`,
    );
  }

  async function network() {
    const current = ++generation;
    const area = $('#hosting-step', el);
    mount(area, h`<p role="status">Checking this office’s private network…</p>`);
    let status;
    try {
      status = await (await api.request('setup/network')).json();
    } catch {
      status = { detail: 'We couldn’t check the network. You can still link a device on the same Wi-Fi.' };
    }
    if (!active() || generation !== current) return;
    const devices = api.current().devices.filter((d) => !d.revoked && d.id !== api.current().me.id);
    mount(
      area,
      h`<div class="host-step">
      <strong>${status.connected ? (status.privateNetwork || 'Private network') + ' detected' : 'Connect your devices privately'}</strong>
      <p>${status.detail || 'Put both devices on the same Wi-Fi or private network, then link them below.'}</p>
      <p>Keep this computer awake while it runs your work.</p>
      <div class="actions">${status.links?.map((item) => externalLink(item.url, item.name))}</div>
      ${button('recheck', 'Check again', 'refresh')}
    </div>
    ${link()}
    ${
      devices.length > 0 &&
      h`<details class="host-more"><summary>Manage linked devices</summary>
      ${devices.map(
        (d) => h`<div class="list-item"><span>${d.name}</span>
        <button type="button" data-host="revoke" data-id="${d.id}" class="btn danger">Revoke access</button>
      </div>`,
      )}
    </details>`
    }`,
    );
  }

  async function providers() {
    const area = $('#hosting-step', el);
    const current = ++generation;
    mount(area, h`<p role="status">Checking hosting options…</p>`);
    try {
      catalog ??= await (await api.request('hosting')).json();
      if (!active() || generation !== current) return;
      const choices = catalog.plans?.filter((plan) => plans.includes(plan.id));
      if (!choices?.length) throw new Error('No hosting options were found.');
      mount(
        area,
        h`<p>Set up a separate office on a server you control. Your files and running work stay here until you move them.</p>
        ${select(
          'hosting',
          'Where should it run?',
          [['', 'Choose a provider'], ...choices.map((p) => [p.id, names[p.id]])],
          '',
        )}
        <div id="hosting-plan" class="stack"></div>`,
      );
      const choice = $('[name=hosting]', area);
      choice.onchange = () => review(byID(choices, choice.value));
    } catch (e) {
      if (active() && generation === current) mount(area, errorHTML(e.message));
    }
  }

  function review(plan) {
    generation++;
    const area = $('#hosting-plan', el);
    $('#hosting-error', el).replaceChildren();
    if (!plan) return area.replaceChildren();
    mount(
      area,
      h`<div class="host-step">
        <strong>${plan.name}</strong>
        <p>${plan.estimate}</p>
        <small>Review the final price before creating a server. Preparing the instructions costs nothing.</small>
      </div>
      ${planDetails(plan, catalog)}
      <details class="host-more"><summary>Advanced</summary>
        <div class="stack">
          ${select(
            'host-arch',
            'Server processor',
            [
              ['amd64', 'Intel or AMD'],
              ['arm64', 'Arm'],
            ],
            plan.id === 'oracle' ? 'arm64' : 'amd64',
          )}
          ${field('host-domain', 'Public domain (optional)', '', {
            placeholder: 'office.example.com',
            hint: 'Leave blank to use a private network and a one-time invitation.',
          })}
        </div>
      </details>
      ${button('prepare', 'Prepare setup', 'arrow', 'solid')}
      <div id="hosting-result" class="stack"></div>`,
    );
    const clear = () => {
      generation++;
      $('#hosting-result', area).replaceChildren();
      $('#hosting-error', el).replaceChildren();
    };
    $('[name=host-domain]', area).oninput = clear;
    $('[name=host-arch]', area).onchange = clear;
  }

  async function prepare() {
    const provider = $('[name=hosting]', el).value;
    const plan = byID(catalog.plans, provider);
    if (!plan || !plans.includes(provider)) return;
    const result = $('#hosting-result', el);
    const current = ++generation;
    const domain = $('[name=host-domain]', el).value.trim();
    const arch = $('[name=host-arch]', el).value;
    mount(result, h`<p role="status">Preparing your setup…</p>`);
    let guide;
    try {
      guide = await api.post('setup/host', { provider, arch, domain });
      if (!guide.script) throw new Error('This office could not prepare your setup.');
    } catch (e) {
      if (!active() || generation !== current) return;
      mount(
        result,
        h`${errorHTML([404, 405].includes(e.status) ? 'Use the manual instructions in Costs, limits and setup details with this version of Agency.' : e.message)}
        ${externalLink(plan.consoleURL, 'Open ' + names[provider], 'btn soft')}`,
      );
      return;
    }
    if (!active() || generation !== current) return;
    mount(
      result,
      h`<div class="host-step">
      <strong>Your instructions are ready.</strong>
      <p>You’re still in this office. Complete the steps on your server to start a separate one.</p>
      <ol>${guide.steps?.map((step) => h`<li>${step}</li>`)}</ol>
      <div class="actions">
        ${button('copy', 'Copy setup script', 'copy')}
        ${externalLink(guide.consoleURL || plan.consoleURL, provider === 'vps' ? 'Open server guide' : 'Open ' + names[provider], 'btn solid')}
      </div>
      <div class="sr" role="status" id="host-copy-status"></div>
      <details class="host-more"><summary>Review script</summary>
        <textarea name="setup-script" aria-label="Setup script" readonly rows="5" spellcheck="false" autocomplete="off">${guide.script}</textarea>
      </details>
      <details class="host-more"><summary>Stop and remove</summary><p>${guide.cleanup || plan.cleanup}</p></details>
    </div>
    <p>Use the invitation from the new server to connect to its office. To link another device to your current office, use the button below.</p>
    ${button('invite', 'Link my office', 'phone')}`,
    );
    result.scrollIntoView({ block: 'nearest' });
  }

  el.onclick = async (event) => {
    const control = event.target.closest('[data-host]');
    if (!control || control.disabled || !active()) return;
    const action = control.dataset.host;
    control.disabled = true;
    $('#hosting-error', el).replaceChildren();
    try {
      if (action === 'network' || action === 'always') return show(action);
      if (action === 'recheck') return await network();
      if (action === 'prepare') return await prepare();
      if (action === 'invite') return api.invite();
      if (action === 'copy') {
        const script = $('[name=setup-script]', el);
        try {
          await navigator.clipboard.writeText(script.value);
          control.textContent = 'Copied';
          const status = $('#host-copy-status', el);
          if (status) status.textContent = 'Setup script copied.';
        } catch {
          script.closest('details').open = true;
          script.select();
          control.textContent = 'Copy the selected script';
        }
      }
      if (action === 'revoke') {
        const device = byID(api.current().devices, control.dataset.id);
        if (!device || device.revoked || device.id === api.current().me.id) return;
        if (
          (await api.confirmAction(
            'Revoke access?',
            device.name + ' will lose access. Its work may pause.',
            'Revoke device',
            true,
          )) &&
          active()
        ) {
          await api.action('revoke', { id: device.id });
          if (active() && view === 'network') return await network();
        }
      }
    } catch (e) {
      if (active()) mount($('#hosting-error', el), errorHTML(e.message));
    } finally {
      if (control.isConnected) control.disabled = false;
    }
  };
  show(initial);
}

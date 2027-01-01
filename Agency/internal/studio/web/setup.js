import { $, $$, byID, h, icon, mount, select, field, txt, human } from './ui.js';
import { providers, newId } from './settings.js';
import { deviceVoices, preferredVoice, chooseDeviceVoice, speakOnDevice } from './device-voices.js';

// The office address is already implicit in localStorage's origin. Include the
// host identity as well, since another office can later reuse a loopback port.
export const setupKey = (s) => 'agency.setup.v2.' + JSON.stringify([s.node || s.host, s.me.id]);

export function needsSetup(s) {
  try {
    return !['later', 'done'].includes(localStorage.getItem(setupKey(s)));
  } catch {
    return true;
  }
}

export function verificationLink(value) {
  try {
    const u = new URL(value);
    if (u.href === 'https://auth.openai.com/codex/device') return u.href;
  } catch {
    // A malformed or unrelated sign-in destination is never actionable.
  }
  return '';
}

export function effortChoices(m, provider) {
  const levels = [...new Set(m?.efforts || [])].filter((x) => typeof x === 'string' && x && x !== 'auto');
  const binary =
    provider === 'ollama' && levels.length === 2 && levels.includes('none') && levels.includes('high');
  const name = (value) => (binary ? (value === 'none' ? 'Off' : 'On') : human(value));
  const auto = levels.includes(m?.defaultEffort) ? 'Automatic · ' + name(m.defaultEffort) : 'Automatic';
  return [['auto', auto], ...levels.map((x) => [x, name(x)])];
}

export const modelContext = (model, local) =>
  local ? Math.min(4096, model?.context || 4096) : model?.context || 0;

export function eligible(s) {
  return s.profiles.filter((p) => p.local || (s.me.owner && !s.localOnly));
}

export function preferredModel(s) {
  const usable = eligible(s);
  const saved = byID(usable, s.defaultModel);
  return saved?.ready ? saved.id : usable.find((p) => p.ready)?.id || usable[0]?.id || '';
}

const localProviders = ['ollama', 'lmstudio', 'mlx'];
const providerName = (id) => providers.find(([key]) => key === id)?.[1] || id;

export function onHost(provider, baseURL) {
  if (provider === 'codex') return false;
  if (!baseURL) return localProviders.includes(provider);
  try {
    const u = new URL(baseURL);
    return (
      ['http:', 'https:'].includes(u.protocol) &&
      (['localhost', '[::1]'].includes(u.hostname) || /^127\.\d+\.\d+\.\d+$/.test(u.hostname))
    );
  } catch {
    return false;
  }
}

const button = (key, title, style = 'soft', symbol = '', disabled = false) =>
  h`<button type="button" data-setup="${key}" class="btn ${style}" ${disabled && h`disabled`}>${symbol && icon(symbol, 17)}${title}</button>`;
const row = (key, title, detail, symbol) => h`<button type="button" class="setup-row" data-setup="${key}">
  ${icon(symbol, 20)}<span><strong>${title}</strong><small>${detail}</small></span>${icon('right', 17)}</button>`;
const title = (text, hint) => h`<div class="setup-title"><h3 tabindex="-1">${text}</h3><p>${hint}</p></div>`;
const voiceProvider = (id) => id?.split(':')[0] || 'local';

export function accountLink(service) {
  if (!service?.loginURL) return '';
  try {
    const address = new URL(service.loginURL);
    if (address.protocol === 'https:' && !address.username && !address.password && !address.hash)
      return address.href;
  } catch {
    /* Skip malformed account destinations. */
  }
  return '';
}

function accountPage(service) {
  const url = accountLink(service);
  return (
    url &&
    h`<a class="link setup-account" href="${url}" target="_blank" rel="noopener noreferrer" referrerpolicy="no-referrer">
    Open ${service.name} account ${icon('upRight', 15)}</a>`
  );
}

export function scannedServices(result) {
  return (result?.providers || []).filter(
    (service) =>
      !result.onDevice || (service.method !== 'local' && !onHost(service.provider, service.baseURL)),
  );
}
const modelName = (model) =>
  model.name && model.name.toLowerCase() !== model.id.toLowerCase()
    ? model.name + ' · ' + model.id
    : model.name || model.id;

export function startSetup(api, initial) {
  const entry = api.current();
  const owner = entry.me.owner;
  const key = setupKey(entry);
  const controller = new AbortController();
  const { signal } = controller;
  const sheet = api.root;
  let panel,
    codex = initial?.codex,
    stage,
    poll,
    busy = false,
    savedID = '',
    accountError = '';
  let models = [],
    prefs,
    library = [],
    preview,
    previewURL,
    microphone,
    stopMeter;
  let scan,
    scanning,
    scanError = '',
    source,
    speechPreview,
    voiceGroups = [];
  const live = () =>
    !signal.aborted && sheet.open && panel?.isConnected && api.current()?.me.id === entry.me.id;
  const get = (path) => api.request(path, { signal }).then((r) => r.json());
  const post = (path, body) => api.post(path, body, signal);
  const getProfile = (id) => byID(api.current()?.profiles, id);
  const active = () => getProfile(preferredModel(api.current()));
  const fieldValue = (name) => $(`[name="${name}"]`, panel)?.value.trim() || '';
  const feedback = (text) => txt('#setup-note', text, sheet);
  const fail = (text) => {
    if (!live()) return;
    feedback('');
    txt('#sheet-error', text, sheet);
    $('#sheet-error', sheet)?.scrollIntoView({ block: 'nearest' });
  };

  function stopSound() {
    speechPreview?.abort();
    speechPreview = null;
    if (preview) {
      preview.pause();
      preview.removeAttribute('src');
      preview = null;
    }
    if (previewURL) URL.revokeObjectURL(previewURL);
    previewURL = null;
  }
  function stopMic() {
    stopMeter?.();
    stopMeter = null;
    microphone?.getTracks().forEach((track) => track.stop());
    microphone = null;
  }
  function teardown() {
    clearTimeout(poll);
    controller.abort();
    stopMic();
    stopSound();
    sheet.classList.remove('studio-setup');
    delete sheet.dataset.setupStep;
    codex = null;
    panel?.replaceChildren();
  }
  function remember(mode) {
    try {
      localStorage.setItem(key, mode);
    } catch {
      /* Access can be disabled in a private window. */
    }
  }
  function dismiss(mode = 'later') {
    remember(mode);
    api.close();
  }

  api.open(
    h`<span class="brand">Agency</span><span class="setup-caption">Setup</span>`,
    h`<div class="setup-frame">
       <div class="setup-panel"></div>
       <p role="status" id="setup-note"></p>
       <footer class="setup-foot"><button type="button" class="linkish" data-setup="later">Set up later</button>
       <div class="setup-progress" aria-hidden="true"><i></i><i></i><i></i></div></footer>
      </div>`,
    false,
    teardown,
  );
  sheet.classList.add('studio-setup');
  panel = $('.setup-panel', sheet);
  sheet.addEventListener('cancel', () => remember('later'), { signal });
  sheet.addEventListener(
    'click',
    (event) => {
      if (event.target.closest('[data-action=close]')) remember('later');
    },
    { signal },
  );
  sheet.addEventListener(
    'click',
    (event) => {
      const target = event.target.closest('[data-setup]');
      if (!target || target.disabled) return;
      const op = target.dataset.setup;
      if (op === 'later') return dismiss(stage === 'done' ? 'done' : 'later');
      if (op === 'mic' && microphone) return endMic();
      perform(() => choose(op));
    },
    { signal },
  );
  panel.addEventListener(
    'change',
    (event) => {
      const id = event.target.name;
      if (id === 'setup-found') return foundChoice();
      if (id === 'setup-provider') return modelForm(fieldValue(id));
      if (id === 'setup-model') return perform(() => selectModel());
      if (id === 'setup-voice') {
        stopSound();
        const value = fieldValue(id);
        const provider = value.startsWith('connect:') ? value.slice(8) : voiceProvider(value);
        voiceFields(provider);
        return;
      }
      if (id === 'setup-synthesis') stopSound();
    },
    { signal },
  );
  panel.addEventListener(
    'input',
    (event) => {
      if (['setup-key', 'setup-url'].includes(event.target.name)) {
        savedID = '';
        models = [];
        $('#setup-models', panel)?.replaceChildren();
      }
    },
    { signal },
  );
  panel.addEventListener(
    'submit',
    (event) => {
      event.preventDefault();
      if (stage === 'model')
        perform(() => ($('#setup-models select,#setup-manual', panel) ? saveProfile() : discover()));
      if (stage === 'voice') perform(connectVoice);
    },
    { signal },
  );
  document.addEventListener(
    'visibilitychange',
    () => {
      if (document.hidden && microphone) endMic();
    },
    { signal },
  );

  async function perform(task) {
    if (!live() || busy) return;
    busy = true;
    feedback('');
    txt('#sheet-error', '', sheet);
    const controls = $$('input:enabled,select:enabled,button:enabled', panel);
    panel.setAttribute('aria-busy', 'true');
    for (const c of controls) c.disabled = true;
    try {
      await task();
    } catch (e) {
      if (live() && e.name !== 'AbortError') fail(e.message);
    } finally {
      busy = false;
      panel.removeAttribute('aria-busy');
      for (const c of controls) if (c.isConnected) c.disabled = false;
    }
  }

  function display(name, markup, step = 1) {
    if (!live()) return;
    clearTimeout(poll);
    stopMic();
    stopSound();
    feedback('');
    txt('#sheet-error', '', sheet);
    stage = name;
    sheet.dataset.setupStep = String(step);
    const later = $('[data-setup=later]', sheet);
    later.hidden = name === 'done';
    later.textContent = name === 'voice' ? 'Skip voice setup' : 'Set up later';
    mount(panel, markup);
    $('h3', panel)?.focus({ preventScroll: true });
    sheet.scrollTop = 0;
  }

  async function allowHosted() {
    if (!owner || !live()) return false;
    if (!api.current().localOnly) return true;
    if (
      !(await api.confirmAction(
        'Allow hosted services?',
        'This changes the policy for the whole office. Configured providers can receive future work or speech you choose to share. Usage charges may apply.',
        'Allow hosted services',
      )) ||
      !live()
    )
      return false;
    await api.action('localOnly', { enabled: false });
    return live() && !api.current().localOnly;
  }

  function accountLabel() {
    if (!codex) return 'Checking ChatGPT…';
    if (codex.signedIn) return 'Continue with ChatGPT';
    if (['starting', 'pending'].includes(codex.state)) return 'Finish ChatGPT sign-in';
    if (!codex.available || ['apikey', 'other'].includes(codex.method)) return 'ChatGPT sign-in options';
    return 'Sign in with ChatGPT';
  }

  function accountHint() {
    return (
      accountError ||
      (codex?.signedIn
        ? 'Signed in. Choose a model to test your access.'
        : 'Use your ChatGPT plan through Codex.')
    );
  }

  function scanCounts() {
    if (scanError) return scanError;
    if (!scan) return 'Checking this office for models and voices…';
    const count = scannedServices(scan).reduce((n, s) => n + s.models.length, 0);
    const voices = (scan.voices || []).reduce((n, s) => n + s.voices.length, deviceVoices().length);
    return (
      count +
      ' model' +
      (count === 1 ? '' : 's') +
      ' · ' +
      voices +
      ' voice' +
      (voices === 1 ? '' : 's') +
      ' found'
    );
  }
  async function scanOffice() {
    if (!owner || scanning) return scanning;
    scanError = '';
    const activeScan = get('setup/scan')
      .then((data) => {
        if (!live()) return;
        scan = data;
      })
      .catch(() => {
        scanError = 'Scan unavailable. Retry or connect manually.';
      })
      .finally(() => {
        scanning = null;
        if (live() && stage === 'welcome') drawChoices();
        if (live() && stage === 'voice' && $('#setup-all-voices', panel) && scan) {
          for (const group of voiceGroups) {
            const found = byID(scan.voices, group.id);
            if (found && found.voices?.length && group.source === 'unknown') {
              group.voices = found.voices;
              group.source = found.source;
              group.loginURL = found.loginURL;
            }
          }
          const previous = fieldValue('setup-voice');
          drawVoices(previous || prefs?.voice, Boolean(previous));
        }
      });
    scanning = activeScan;
    return activeScan;
  }
  function drawChoices() {
    const box = $('#setup-detected', panel);
    if (!box) return;
    const services = scannedServices(scan);
    const linked = services.filter((s) => s.models?.length);
    const others = services.filter((s) => !s.models?.length && s.provider !== 'codex');
    const suggested = active();
    const recommended =
      suggested?.local && suggested.ready
        ? linked.find(
            (s) =>
              s.method === 'local' &&
              s.provider === suggested.provider &&
              s.baseURL === suggested.baseURL &&
              byID(s.models, suggested.model),
          )
        : null;
    const advanced = $('.setup-advanced', panel);
    if (advanced && scan?.onDevice) $('[data-setup=local]', advanced)?.remove();
    const named = $('[data-setup=provider]', advanced || panel);
    if (named && scan?.onDevice)
      named.querySelector('small').textContent = 'OpenAI, Anthropic, Gemini or another HTTPS service';
    mount(
      box,
      h`<div class="setup-summary"><small id="setup-counts" role="status">${scanCounts()}</small>
        <button type="button" data-setup="scan" class="ib" aria-label="Scan again" title="Scan again" ${scanning && h`disabled`}>${icon('refresh', 16)}</button></div>
      ${
        services.length > 0 &&
        h`<label class="field"><span>Models and connections</span>
        <select name="setup-found">
          <option value="">Choose a model or provider</option>
          ${linked.map((s) => h`<optgroup label="${s.name}">${s.models.map((m, i) => h`<option value="${services.indexOf(s)}.${i}" ${recommended === s && suggested.model === m.id && h`selected`}>${s.name} · ${modelName(m)}</option>`)}</optgroup>`)}
          ${others.length > 0 && h`<optgroup label="More connections">${others.map((s) => h`<option value="${services.indexOf(s)}">${s.name}${s.configured ? ' · Connected' : ''}</option>`)}</optgroup>`}
        </select></label><div id="setup-picked" class="setup-fields"></div>`
      }`,
    );
    if (recommended && fieldValue('setup-found')) foundChoice();
  }
  function matchProfile(service, item) {
    if (!service || !item) return;
    const saved = getProfile(service.profileID);
    const same = (p) =>
      p &&
      p.provider === service.provider &&
      p.model === item.id &&
      (p.baseURL || '') === (service.baseURL || '');
    if (same(saved)) return saved;
    if (!service.profileID && service.method === 'local') return api.current().profiles.find(same);
  }
  function foundChoice() {
    const picked = $('#setup-picked', panel);
    const value = fieldValue('setup-found');
    savedID = '';
    source = null;
    models = [];
    txt('#sheet-error', '', sheet);
    if (!value) return picked.replaceChildren();
    const [providerIndex, modelIndex] = value.split('.');
    source = scannedServices(scan)[providerIndex];
    if (!source) return picked.replaceChildren();
    const item = source.models[modelIndex];
    const profile = matchProfile(source, item);
    if (!item) {
      mount(
        picked,
        h`<small>${source.detail}</small>${accountPage(source)}
        ${button('open-service', 'Connect ' + source.name, 'solid', 'arrow')}`,
      );
      return;
    }
    models = source.models;
    mount(
      picked,
      h`<input type="hidden" name="setup-provider" value="${source.provider}">
      <input type="hidden" name="setup-url" value="${source.baseURL}">
      <input type="hidden" name="setup-model" value="${item.id}">
      <div id="setup-efforts"></div>
      ${button('test', profile?.ready ? 'Continue' : source.configured || source.method === 'local' ? 'Test connection' : 'Connect ' + source.name, 'solid', 'arrow')}`,
    );
    paintEfforts(item);
    const selector = $('[name=setup-effort]', picked);
    if (profile?.effort && [...selector.options].some((o) => o.value === profile.effort))
      selector.value = profile.effort;
    if (source.provider === 'ollama' && !item.context && item.source !== 'model') {
      const service = source;
      void post('setup/catalog', { ...connection(), model: item.id })
        .then((result) => {
          if (!live() || source !== service || fieldValue('setup-model') !== item.id || !selector.isConnected)
            return;
          const detail = byID(result.models, item.id);
          if (!detail) return;
          const previous = selector.value;
          Object.assign(item, detail, { details: true });
          paintEfforts(item);
          if (effortChoices(item, service.provider).some(([value]) => value === previous))
            $('[name=setup-effort]', panel).value = previous;
        })
        .catch(() => {
          /* Existing scan metadata remains available. */
        });
    }
  }

  function welcome() {
    savedID = '';
    source = null;
    models = [];
    const existing = eligible(api.current());
    const intro = owner
      ? title('Choose your model', 'Set a default for new briefs, then give your Director a voice.')
      : title('Set up this browser', 'You have access to the local models and rooms your host shared.');
    const connect = accountLabel();
    display(
      'welcome',
      h`${intro}
      ${
        owner &&
        h`<div class="setup-primary">
        ${button('chatgpt', connect, 'solid', codex?.signedIn ? 'arrow' : 'upRight', !codex)}
        <small>${accountHint()}</small>
      </div>`
      }
      ${owner && h`<div id="setup-detected" class="setup-fields"></div>`}
      <div class="setup-list">
        ${row('voices', owner ? 'Choose a voice' : 'Check this device', owner ? 'Device and connected voice libraries' : 'Try the microphone and local playback', 'phone')}
        ${!owner && existing.length > 0 && row('existing', 'Select a local model', active()?.name, 'check')}
      </div>
      ${
        owner &&
        h`<details class="setup-advanced"><summary>Manual setup</summary>
        ${row('provider', 'Connect a model API', 'OpenAI, Anthropic, Gemini or another endpoint', 'model')}
        ${!scan?.onDevice && row('local', 'Find local models', 'Ollama, LM Studio or MLX', 'screen')}
        ${existing.length > 0 && row('existing', 'Use a saved model', active()?.name, 'check')}
      </details>`
      }`,
    );
    if (owner) drawChoices();
  }

  async function status() {
    try {
      const reply = await get('setup');
      if (!live() || !['welcome', 'sign-in'].includes(stage)) return;
      codex = reply.codex;
      accountError = '';
      if (stage === 'sign-in') signInPage();
      else if (stage === 'welcome') updateAccount();
    } catch {
      if (!live() || !['welcome', 'sign-in'].includes(stage)) return;
      codex = { available: false };
      accountError = 'Couldn’t check this host. Retry or choose another provider.';
      if (stage === 'sign-in') signInPage();
      else updateAccount();
    }
  }

  function updateAccount() {
    // Do not steal focus or replace controls if someone is already navigating.
    const area = $('.setup-primary', panel);
    if (!area) return;
    const c = $('button', area);
    c.disabled = false;
    mount(c, h`${icon(codex.signedIn ? 'arrow' : 'upRight', 17)}${accountLabel()}`);
    txt('small', accountHint(), area);
  }

  function signInPage() {
    if (codex?.signedIn) {
      display(
        'sign-in',
        h`${title('Signed in to ChatGPT', 'Check which models your plan offers on this host.')}
        ${button('chatgpt', 'Continue with ChatGPT', 'solid', 'arrow')}
        ${button('back', 'Other connections', 'linkish', 'left')}`,
      );
      return;
    }
    if (['pending', 'starting'].includes(codex?.state)) {
      const link = verificationLink(codex.verificationUri);
      const waiting = codex.state === 'starting';
      const ready = link && codex.userCode;
      if (
        stage !== 'sign-in' ||
        !$('#setup-login', panel) ||
        $('#setup-login a', panel)?.href !== (link || undefined) ||
        $('#setup-login code', panel)?.textContent !== (codex.userCode || undefined)
      ) {
        display(
          'sign-in',
          h`${title('Sign in with ChatGPT', ready ? 'Enter this one-time code on OpenAI’s sign-in page. Keep it private.' : waiting ? 'Requesting a code from OpenAI…' : 'Finish signing in on the device that started this request.')}
          <div id="setup-login">${
            ready &&
            h`<code>${codex.userCode}</code>
            <a class="btn solid" href="${link}" rel="noopener noreferrer" referrerpolicy="no-referrer" target="_blank">Open OpenAI sign-in ${icon('upRight', 17)}</a>`
          }</div>
          ${button('cancel-login', ready || waiting ? 'Cancel sign-in' : 'Back', 'linkish', 'left')}`,
        );
      }
      poll = setTimeout(status, 2700);
      return;
    }
    const otherMethod = ['apikey', 'other'].includes(codex?.method);
    display(
      'sign-in',
      h`${title(
        'ChatGPT on your host',
        accountError ||
          codex?.message ||
          (otherMethod
            ? 'Codex is using another sign-in method. Switch accounts in Codex on the host first, or connect an API below.'
            : !codex?.available
              ? 'Install Codex on the office host, then come back to sign in.'
              : 'Sign-in didn’t finish. Start again or choose another provider.'),
      )}
      ${button('retry-login', 'Check again', 'soft', 'refresh')}
      ${button('provider', 'Connect a model API', 'solid', 'model')}
      ${button('back', 'Other connections', 'linkish', 'left')}`,
    );
  }

  function modelForm(provider, service = null) {
    if (!owner) return;
    source = service;
    savedID = '';
    models = [];
    const codex = provider === 'codex';
    const local = localProviders.includes(provider);
    const choices = providers.filter(([id]) => id !== 'codex' && localProviders.includes(id) === local);
    display(
      'model',
      h`${title(
        service
          ? service.name
          : codex
            ? 'Choose a ChatGPT model'
            : local
              ? 'Find a local model'
              : 'Connect a model API',
        service
          ? service.detail || 'Use the existing provider connection, or connect your account.'
          : codex
            ? 'These models and reasoning levels are available to your account.'
            : local
              ? 'Choose an installed model or enter a service address.'
              : 'Use a provider key or a credential already configured on the host. API billing is separate from ChatGPT.',
      )}
      <form class="setup-fields" autocomplete="off">
        ${
          service
            ? h`<input type="hidden" name="setup-provider" value="${service.provider}">
            <input type="hidden" name="setup-url" value="${service.baseURL}">
            ${accountPage(service)}
            ${!service.configured && service.method === 'api' && field('setup-key', 'API key', '', { type: 'password', autocomplete: 'new-password', placeholder: 'From your ' + service.name + ' account' })}`
            : codex
              ? h`<input type="hidden" name="setup-provider" value="codex">`
              : h`${select('setup-provider', 'Provider', choices, provider)}
            ${field('setup-url', 'Base URL', '', { type: 'url', required: provider === 'compatible', placeholder: provider === 'compatible' ? 'https://your-host.example/v1' : 'Use provider default', hint: 'Use HTTPS outside this host. Keep credentials out of URLs.' })}
            ${field('setup-key', 'API key', '', { type: 'password', autocomplete: 'new-password', placeholder: local ? 'Optional' : 'Use a saved host key or enter one' })}`
        }
        <div class="setup-inline">
          ${button('discover', 'Find models', 'soft', 'search')}
          ${!codex && button('manual', 'Enter model ID', 'linkish')}
        </div>
        <div class="setup-fields" id="setup-models"></div>
      </form>
      ${button('back', 'Other connections', 'linkish', 'left')}`,
    );
  }

  function connection() {
    const provider = fieldValue('setup-provider'),
      baseURL = fieldValue('setup-url');
    if (provider === 'compatible' && !baseURL) throw new Error('Enter the compatible endpoint’s base URL.');
    if (baseURL) {
      let url;
      try {
        url = new URL(baseURL);
      } catch {
        throw new Error('Enter the complete endpoint URL.');
      }
      if (
        url.username ||
        url.password ||
        url.search ||
        url.hash ||
        !(url.protocol === 'https:' || (url.protocol === 'http:' && onHost(provider, baseURL)))
      )
        throw new Error('Use a trusted HTTPS or local endpoint without credentials or query parameters.');
    }
    if (scan?.onDevice && onHost(provider, baseURL))
      throw new Error('Choose the HTTPS address of a reachable provider.');
    return {
      provider,
      baseURL,
      key: provider === 'codex' ? '' : fieldValue('setup-key'),
      ...(source?.profileID && { profileID: source.profileID }),
    };
  }

  function modelOptions(manual = false) {
    mount(
      $('#setup-models', panel),
      h`
      ${
        manual
          ? h`<label class="field"><span>Model ID</span><input id="setup-manual" name="setup-model" required autocomplete="off" placeholder="Exact model ID"></label>`
          : select(
              'setup-model',
              'Model',
              models.map((m) => [
                m.id,
                m.name && m.name !== m.id && m.name.toLowerCase() !== m.id.toLowerCase()
                  ? m.name + ' · ' + m.id
                  : m.name || m.id,
              ]),
              models[0]?.id,
            )
      }
      <div id="setup-efforts"></div>
      ${button('test', 'Save and test', 'solid', 'arrow')}`,
    );
    paintEfforts(manual ? null : models[0]);
  }

  function paintEfforts(model) {
    const provider = fieldValue('setup-provider');
    const choices = effortChoices(model, provider);
    const facts = [];
    const context = modelContext(model, onHost(provider, fieldValue('setup-url')));
    if (context > 0) facts.push(context.toLocaleString() + ' tokens of context');
    if (choices.length < 2) facts.push('No adjustable levels reported');
    else if (model.source === 'adapter') facts.push('Suggested by the adapter. Test to confirm.');
    else facts.push('Available for this model');
    mount(
      $('#setup-efforts', panel),
      select('setup-effort', 'Reasoning', choices, 'auto', facts.join(' · ')),
    );
  }

  async function selectModel() {
    const model = byID(models, fieldValue('setup-model'));
    if (!model) return;
    paintEfforts(model);
    const provider = fieldValue('setup-provider');
    if (
      provider !== 'ollama' ||
      model.details ||
      model.source === 'model' ||
      model.context > 0 ||
      !onHost(provider, fieldValue('setup-url'))
    )
      return;
    const answer = await post('setup/catalog', { ...connection(), model: model.id });
    if (!live() || fieldValue('setup-model') !== model.id) return;
    const updated = byID(answer.models, model.id);
    if (updated) {
      Object.assign(model, updated, { details: true });
      paintEfforts(model);
    }
  }

  async function discover() {
    const input = connection();
    if (savedID && !input.key) input.profileID = savedID;
    if (!onHost(input.provider, input.baseURL) && !(await allowHosted())) return;
    if (!live()) return;
    feedback('Reading available models…');
    const found = await post('setup/catalog', input);
    if (!live()) return;
    models = found.models || [];
    if (!models.length) {
      if (input.provider !== 'codex') modelOptions(true);
      throw new Error('No models returned. Check provider access or try another connection.');
    }
    modelOptions();
    feedback('');
    await selectModel();
  }

  async function costConsent(name, local) {
    if (local) return true;
    if (!(await allowHosted())) return false;
    return api.confirmAction(
      'Test this model?',
      'Send a short connection check to ' +
        name +
        '. The test uses your plan or API billing. It includes no work from your office.',
      'Run test',
    );
  }

  async function testProfile(profile, preapproved = false) {
    if (!owner || !profile) throw new Error('Choose an available profile.');
    if (
      !preapproved &&
      !(await costConsent(profile.name, profile.local && !profile.inputPrice && !profile.outputPrice))
    )
      return;
    if (!live()) return;
    feedback('Testing ' + profile.model + '…');
    await api.action('test', { model: profile.id });
    if (!live()) return;
    const checked = getProfile(profile.id);
    if (!checked?.ready)
      throw new Error('The host could not confirm this model. Check it again before continuing.');
    verified(checked);
  }

  async function saveProfile() {
    const input = connection();
    const id = fieldValue('setup-model');
    if (!id) throw new Error('Choose a model or enter its exact ID.');
    const selected = $('#setup-manual', panel) ? null : byID(models, id);
    const request = fieldValue('setup-effort');
    const effort = effortChoices(selected, input.provider).some(([v]) => v === request) ? request : 'auto';
    const local = onHost(input.provider, input.baseURL) && !/(:cloud|-cloud|@cloud)/i.test(id);
    const current = matchProfile(source, selected);
    if (
      source &&
      !source.configured &&
      source.method === 'api' &&
      !input.key &&
      !input.profileID &&
      !savedID
    ) {
      if (stage === 'welcome') return modelForm(source.provider, source);
      throw new Error('Enter your provider API key first.');
    }
    if (
      current &&
      !input.key &&
      (current.effort === effort ||
        (effort === 'auto' && ['', 'inherit', 'auto'].includes(current.effort || '')))
    ) {
      if (!local && !(await allowHosted())) return;
      return current.ready ? verified(current) : testProfile(current);
    }
    if (!(await costConsent(input.baseURL || providerName(input.provider), local)) || !live()) return;
    const profile = {
      id: savedID || 'setup-' + newId(),
      provider: input.provider,
      model: id,
      name:
        (source?.name || (input.provider === 'codex' ? 'ChatGPT' : providerName(input.provider))) +
        ' · ' +
        id,
      baseURL: input.baseURL,
      effort,
      context: modelContext(selected, local),
      maxOutput: 0,
      concurrency: 1,
      tools: false,
      inputPrice: 0,
      outputPrice: 0,
    };
    feedback('Saving the connection on the host…');
    const result = await api.action('profile', {
      profile,
      ...(input.key ? { key: input.key } : input.profileID ? { id: input.profileID } : {}),
    });
    if (!live()) return;
    savedID = result.id;
    const keyField = $('[name=setup-key]', panel);
    if (keyField) {
      keyField.value = '';
      keyField.placeholder = 'Use the saved key';
    }
    await testProfile(getProfile(result.id), true);
  }

  function existingModels() {
    const usable = eligible(api.current());
    display(
      'saved',
      h`${title(
        'Saved models',
        owner
          ? 'Use a ready connection or check it again with a short test.'
          : 'Choose the model for this browser’s next brief.',
      )}
      ${select(
        'setup-saved',
        'Model',
        usable.map((p) => [p.id, p.name + (p.ready ? '' : ' · Needs a test')]),
        active()?.id,
      )}
      ${button('saved-use', 'Use this model', 'solid', 'arrow')}
      ${owner && button('saved-test', 'Test connection', 'soft', 'refresh')}
      ${button('back', 'Back', 'linkish', 'left')}`,
    );
  }

  function verified(profile) {
    savedID = profile.id;
    const actual = profile.effectiveEffort;
    display(
      'verified',
      h`${title('Model connected', profile.name)}
      <dl class="setup-facts">
        <div><dt>Connection</dt><dd>${profile.local ? 'On this host' : 'Hosted'}</dd></div>
        <div><dt>Reasoning</dt><dd>${actual === 'unsupported' ? 'Provider default' : effortChoices(byID(models, profile.model), profile.provider).find(([v]) => v === actual)?.[1] || human(actual || 'default')}</dd></div>
        ${profile.context > 0 && h`<div><dt>Context</dt><dd>${profile.context.toLocaleString()} tokens</dd></div>`}
      </dl>
      <p>Use this model for new briefs. Work in progress keeps its current model.</p>
      <label class="check"><input type="checkbox" name="setup-director" checked>
        <span>Use for the Director too</span></label>
      ${!profile.local && h`<small>Hosted conversations need your approval. Keep a local Director for hands-free turns.</small>`}
      ${button('default', 'Use this model', 'solid', 'arrow')}
      ${button('back', 'Other connections', 'linkish', 'left')}`,
    );
  }

  async function adopt(profile) {
    if (!profile || !eligible(api.current()).some((p) => p.id === profile.id))
      throw new Error('That model is no longer available to this device.');
    if (!profile.ready)
      throw new Error(owner ? 'Test the connection first.' : 'Ask the owner to check this connection.');
    if (owner) {
      await api.action('defaultModel', { model: profile.id });
      if (!live()) return;
      if ($('[name=setup-director]', panel)?.checked) await post('voice/settings', { fast: profile.id });
    }
    if (!live()) return;
    api.selectModel(profile.id);
    await voices();
  }

  function micControls() {
    return h`<div class="setup-mic">
      ${button('mic', 'Check microphone', 'soft', 'wave')}
      <meter min="0" max=".18" value="0" aria-label="Microphone level"></meter>
      <small id="setup-mic-result" role="status">A short level check on this device. No audio is saved or sent.</small>
    </div>`;
  }

  function endMic(message = 'Microphone off.') {
    stopMic();
    if (!live() || !$('.setup-mic', panel)) return;
    $('.setup-mic meter', panel).value = 0;
    mount($('[data-setup=mic]', panel), h`${icon('wave', 17)}Check microphone`);
    txt('#setup-mic-result', message, panel);
  }

  async function micTest() {
    if (!navigator.mediaDevices?.getUserMedia || !window.AudioContext)
      throw new Error('A microphone needs a supported browser on HTTPS or this host. You can always type.');
    stopSound();
    txt('#setup-mic-result', 'Requesting microphone access…', panel);
    const ctx = new AudioContext();
    let interval;
    stopMeter = () => {
      clearInterval(interval);
      ctx.close().catch(() => {});
    };
    try {
      await ctx.resume();
      if (!live() || document.hidden || stage !== 'voice') return stopMic();
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      if (!live() || document.hidden || stage !== 'voice') {
        stream.getTracks().forEach((track) => track.stop());
        return stopMic();
      }
      microphone = stream;
      const meter = $('.setup-mic meter', panel),
        source = ctx.createMediaStreamSource(stream);
      const analyser = ctx.createAnalyser();
      analyser.fftSize = 1024;
      const buffer = new Float32Array(analyser.fftSize);
      source.connect(analyser);
      mount($('[data-setup=mic]', panel), h`${icon('stop', 17)}Stop check`);
      txt('#setup-mic-result', 'Speak briefly to check your level.', panel);
      let peak = 0;
      const began = performance.now();
      interval = setInterval(() => {
        analyser.getFloatTimeDomainData(buffer);
        meter.value = Math.sqrt(buffer.reduce((sum, v) => sum + v * v, 0) / buffer.length);
        peak = Math.max(peak, meter.value);
        if (performance.now() - began > 4200 || !stream.active)
          endMic(
            peak > 0.004
              ? 'Sound detected. Microphone off.'
              : 'No sound detected. Check your input and try again.',
          );
      }, 60);
    } catch {
      endMic('Microphone off.');
      throw new Error('Microphone unavailable. Check your browser permissions or continue with text.');
    }
  }

  async function voices() {
    display(
      'voice',
      h`${title('Hear your Director', 'Checking the voice routes available to this office…')}
      ${micControls()}${button('back', 'Back to models', 'linkish', 'left')}`,
      2,
    );
    prefs = await get('voice/settings');
    if (!live()) return;
    voiceGroups = prefs.providers
      .filter((p) => owner || p.id === 'local')
      .map((p) => {
        const detected = byID(scan?.voices, p.id);
        return {
          ...detected,
          ...p,
          models: detected?.models?.length ? detected.models : p.models,
          source: detected?.source || 'unknown',
          voices: detected?.voices || [],
          loginURL: detected?.loginURL,
        };
      });
    const host = byID(voiceGroups, 'local');
    if (host?.tts && !host.voices.length) {
      host.voices = [{ id: 'local:default', name: 'System voice', provider: 'local' }];
    }
    const fast = prefs.fast || 'local';
    const local = eligible(api.current()).filter((p) => p.ready || p.id === fast);
    const inputs = prefs.providers.filter((p) => p.stt && p.ready && (owner || p.id === 'local'));
    display(
      'voice',
      h`${title(
        'Hear your Director',
        owner
          ? 'Pick a voice and check your microphone. Voice API keys are separate from ChatGPT.'
          : 'Check your microphone and preview the voices available on your host.',
      )}
      ${micControls()}
      ${
        owner &&
        local.length > 0 &&
        select(
          'setup-fast',
          'Director model',
          local.map((p) => [p.id, p.name + (p.ready ? '' : ' · Needs a test')]),
          fast,
        )
      }
      <div id="setup-all-voices"></div>
      <div id="setup-service" class="setup-fields"></div>
      ${
        owner &&
        h`<div id="setup-recognition">${
          inputs.length
            ? select(
                'setup-stt',
                'Speech recognition',
                inputs,
                prefs.stt,
                'Hosted conversations need approval before you connect.',
              )
            : h`<p>Recognition is unavailable. Connect a speech provider or type to the Director.</p>`
        }</div>`
      }
      <div class="setup-inline">${button('back', 'Models', 'linkish', 'left')}
        ${button('finish', owner ? 'Save and continue' : 'Continue', 'solid', 'arrow')}</div>`,
      2,
    );
    const device = preferredVoice(entry);
    drawVoices(device || prefs.voice);
    if (host?.tts && !byID(scan?.voices, 'local')?.voices?.length) {
      // Leave other controls active while a slower system voice list arrives.
      void get('voice/voices?provider=local')
        .then((result) => {
          if (live() && stage === 'voice' && result.voices?.length && voiceGroups.includes(host)) {
            host.voices = result.voices;
            drawVoices(fieldValue('setup-voice'), true);
          }
        })
        .catch(() => {});
    }
  }

  function drawVoices(preferred, preserve = false) {
    const all = [
      { id: 'device', name: 'This device', ready: true, tts: true, source: 'device', voices: deviceVoices() },
      ...voiceGroups,
    ];
    library = all.flatMap((g) => g.voices).filter((v) => v.id);
    const existing = byID(library, preferred);
    const service = preferred?.startsWith('connect:') && byID(all, preferred.slice(8));
    const selected =
      existing || service ? preferred : byID(library, 'local:default')?.id || all[0].voices[0]?.id || '';
    mount(
      $('#setup-all-voices', panel),
      h`<label class="field"><span>Voice</span>
      <select name="setup-voice">
        <option value="" ${!selected && h`selected`}>Choose a voice or service</option>
        ${all
          .filter((g) => g.voices.length)
          .map(
            (g) => h`<optgroup label="${g.name}${g.source === 'library' ? ' · Connect to play' : ''}">
          ${g.voices.map((v) => h`<option value="${v.id}" ${selected === v.id && h`selected`}>${v.name || 'Unnamed voice'}${v.language ? ' · ' + v.language : ''} · ${g.name}</option>`)}
        </optgroup>`,
          )}
        ${owner && all.filter((g) => (!g.voices.length || g.id === service?.id) && !['local', 'device'].includes(g.id)).map((g) => h`<option value="connect:${g.id}" ${selected === 'connect:' + g.id && h`selected`}>${g.voices.length ? 'Choose a voice from ' : g.ready ? 'Load ' : 'Connect '}${g.name}</option>`)}
      </select></label>`,
    );
    if (!preserve) voiceFields(service?.id || voiceProvider(selected));
  }

  function voiceFields(id) {
    const p = byID(voiceGroups, id);
    stopSound();
    feedback('');
    txt('#sheet-error', '', sheet);
    const device = id === 'device';
    const needsLink = owner && id !== 'local' && !device && (!p?.configured || !p?.ready);
    const blocked = p?.source === 'library';
    const selected = byID(library, fieldValue('setup-voice'));
    mount(
      $('#setup-service', panel),
      h`
      <input type="hidden" name="setup-speaker" value="${id}">
      ${device && h`<small>Spoken replies use this browser’s local speech engine.</small>`}
      ${blocked && h`<small>From your voice library. Connect ${p.name} to verify this voice before playback.</small>`}
      ${
        needsLink &&
        h`<form class="setup-fields" autocomplete="off">
        ${accountPage(p)}
        ${!p?.configured && field('voice-token', p.name + ' API key', '', { type: 'password', required: true, autocomplete: 'new-password', placeholder: 'Saved on the office host' })}
        ${button('connect-voice', p?.configured ? 'Enable hosted voices' : 'Connect and verify', 'soft', 'lock')}
      </form>`
      }
      ${!needsLink && p?.ready && (blocked || !selected) && button('load-voices', 'Load ' + p.name + ' voices', 'soft', 'refresh')}
      ${
        !needsLink &&
        !blocked &&
        selected &&
        h`<div class="setup-sample">
        ${
          owner && id !== 'local' && p?.models?.length
            ? select(
                'setup-synthesis',
                'Speech model',
                p.models.map((m) => [m, m]),
                prefs.options?.[p.id]?.model,
              )
            : h`<small>${device ? 'This device' : p?.name}</small>`
        }
        ${button('preview', 'Preview', 'soft', 'play')}
      </div><div id="setup-preview"></div>`
      }
      ${!device && id === 'local' && !p?.tts && h`<p>Choose a device voice or connect another service for spoken replies.</p>`}
    `,
    );
  }

  async function connectVoice() {
    if (!owner) return;
    const id = fieldValue('setup-speaker');
    const p = byID(prefs.providers, id);
    if (!p || id === 'local') return;
    const token = fieldValue('voice-token');
    if (!token && !p.configured) throw new Error('Enter the provider’s voice API key.');
    if (!(await allowHosted())) return;
    feedback('Checking the voice service…');
    if (token) await post('voice/key', { provider: id, key: token });
    if (!live()) return;
    const credential = $('[name=voice-token]', panel);
    if (credential) credential.value = '';
    const previous = fieldValue('setup-stt');
    prefs = await get('voice/settings');
    if (!live()) return;
    const inputs = prefs.providers.filter((p) => p.ready && p.stt);
    if (inputs.length)
      mount(
        $('#setup-recognition', panel),
        select(
          'setup-stt',
          'Speech recognition',
          inputs,
          previous || id,
          'Hosted conversations need approval before you connect.',
        ),
      );
    const group = byID(voiceGroups, id);
    if (group) Object.assign(group, byID(prefs.providers, id));
    await loadVoices();
  }

  async function loadVoices() {
    const service = fieldValue('setup-speaker') || 'local';
    if (service !== 'local' && (!owner || api.current().localOnly))
      throw new Error('Allow hosted voice before loading this library.');
    if (!byID(prefs.providers, service)?.ready)
      throw new Error('This provider is not ready. Review its key in Settings.');
    const group = byID(voiceGroups, service);
    if (!group) return;
    const previous = fieldValue('setup-voice');
    feedback('Checking the provider library…');
    const result = await get('voice/voices?' + new URLSearchParams({ provider: service }));
    if (!live()) return;
    feedback('');
    const choices = (result.voices || []).filter((v) => voiceProvider(v.id) === service);
    if (!choices.length)
      throw new Error('No voices returned. Check this connection in Settings or choose another service.');
    group.voices = choices;
    group.source = 'provider';
    const matched = byID(choices, previous);
    drawVoices(matched?.id || (previous.startsWith('connect:') ? choices[0].id : 'connect:' + service));
    if (!matched && !previous.startsWith('connect:'))
      feedback('That voice is not in the connected library. Choose a voice from the updated list.');
  }

  function tuning(id) {
    const model = fieldValue('setup-synthesis');
    if (!model) return {};
    return { ...prefs.options?.[id], model };
  }

  async function previewVoice() {
    const voice = byID(library, fieldValue('setup-voice'));
    if (!voice) throw new Error('Choose a voice to preview.');
    const provider = voiceProvider(voice.id);
    if (provider === 'device') {
      stopSound();
      if (microphone) endMic();
      speechPreview = new AbortController();
      void speakOnDevice(voice.id, 'Agency. Your intent, multiplied.', speechPreview.signal).catch((e) => {
        if (e.name !== 'AbortError') fail(e.message);
      });
      return;
    }
    if (provider !== 'local') {
      const group = byID(voiceGroups, provider);
      if (!group?.ready || group.source === 'library')
        throw new Error('Verify this voice with its provider first.');
      if (!owner || api.current().localOnly) throw new Error('Hosted voice is disabled.');
      if (
        !voice.preview &&
        !(await api.confirmAction(
          'Synthesize a sample?',
          'This voice has no recorded preview. Generating one may use credits from ' +
            byID(prefs.providers, provider)?.name +
            '.',
          'Use hosted voice',
        ))
      )
        return;
    }
    if (!live()) return;
    stopSound();
    if (microphone) endMic();
    feedback('Preparing a sample…');
    const res = await api.request('voice/speak', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      signal,
      body: JSON.stringify({
        voice: voice.id,
        text: 'Agency. Your intent, multiplied.',
        preview: Boolean(voice.preview),
        options: tuning(provider),
      }),
    });
    const data = await res.blob();
    if (!live()) return;
    previewURL = URL.createObjectURL(data);
    preview = new Audio(previewURL);
    preview.controls = true;
    preview.setAttribute('aria-label', 'Voice preview');
    $('#setup-preview', panel).replaceChildren(preview);
    feedback('');
    try {
      await preview.play();
    } catch {
      feedback('Use the audio control to play the sample.');
    }
  }

  async function finish() {
    stopMic();
    stopSound();
    const speaker = fieldValue('setup-speaker') || 'local';
    const voice = fieldValue('setup-voice');
    const fast = fieldValue('setup-fast');
    const stt = fieldValue('setup-stt');
    const data = {};
    const device = speaker === 'device';
    const group = byID(voiceGroups, speaker);
    if (
      !device &&
      speaker !== 'local' &&
      (!voice || !group?.ready || group.source === 'library' || !byID(group.voices, voice))
    )
      throw new Error('Connect this service and choose a verified voice, or skip voice setup.');
    if (voice && !device) {
      data.voice = voice;
      if (fieldValue('setup-synthesis')) data.options = { [speaker]: tuning(speaker) };
    }
    if (stt) data.stt = stt;
    if (fast && fast !== (prefs.fast || 'local')) data.fast = fast;
    if (owner && Object.keys(data).length) {
      if (
        api.current().localOnly &&
        ((voice && !device && speaker !== 'local') ||
          (stt && stt !== 'local') ||
          (fast && !getProfile(fast)?.local))
      )
        throw new Error('The routing policy changed. Choose local connections or reopen Setup.');
      prefs = await post('voice/settings', data);
    }
    if (!live()) return;
    chooseDeviceVoice(entry, device ? voice : '');
    remember('done');
    const model = getProfile(api.selectedModel());
    const outputProvider = byID(prefs.providers, voiceProvider(prefs.voice));
    const voiceName = device
      ? byID(library, voice)?.name || 'This device'
      : outputProvider?.ready && outputProvider.tts
        ? byID(library, prefs.voice)?.name || outputProvider.name
        : 'Text only';
    const provider = byID(prefs.providers, prefs.stt);
    const spoken = provider?.stt && provider.ready;
    const canTalk = api.current().rooms.length > 0;
    display(
      'done',
      h`${title(
        'Your office',
        model?.ready
          ? 'You can change these choices in Settings.'
          : 'Check a model connection in Settings before starting work.',
      )}
      <dl class="setup-facts">
        <div><dt>New briefs</dt><dd>${model?.name || 'Choose a model'}</dd></div>
        <div><dt>Director</dt><dd>${getProfile(prefs.fast || 'local')?.name || 'Choose a model'}</dd></div>
        <div><dt>Voice</dt><dd>${voiceName}</dd></div>
        <div><dt>Recognition</dt><dd>${spoken ? provider.name : 'Text only'}</dd></div>
      </dl>
      ${button('done', 'Open office', 'solid', 'arrow')}
      ${canTalk && button('director', 'Open Director', 'soft', 'phone')}
      ${owner && button('link', 'Link my device', 'linkish', 'screen')}`,
      3,
    );
  }

  async function choose(op) {
    switch (op) {
      case 'chatgpt':
        if (!owner) return;
        if (codex.signedIn) {
          if (!(await allowHosted())) return;
          modelForm('codex');
          return discover();
        }
        if (
          codex.available &&
          !['apikey', 'other'].includes(codex.method) &&
          !['starting', 'pending'].includes(codex.state)
        ) {
          feedback('Starting sign-in…');
          codex = (await post('setup/login', { action: 'start' })).codex;
        }
        if (live()) signInPage();
        return;
      case 'retry-login':
        welcome();
        return status();
      case 'cancel-login':
        clearTimeout(poll);
        if (codex.state === 'starting' || codex.userCode) {
          codex = (await post('setup/login', { action: 'cancel' })).codex;
        }
        return welcome();
      case 'back':
        // The previous page has already been replaced. Keep the new actions
        // available while an optional background account check runs.
        welcome();
        if (owner && !codex) void status();
        return;
      case 'scan':
        if (scanning) return;
        void status();
        txt('#setup-counts', 'Checking connections…', panel);
        void scanOffice();
        return;
      case 'open-service':
        if (!source || !owner) return;
        modelForm(source.provider, source);
        if (source.configured || source.method === 'local') return discover();
        return;
      case 'provider':
        return modelForm('responses');
      case 'local':
        modelForm('ollama');
        return discover();
      case 'manual':
        return modelOptions(true);
      case 'discover':
        return discover();
      case 'test':
        return saveProfile();
      case 'saved-test':
        return testProfile(getProfile(fieldValue('setup-saved')));
      case 'saved-use': {
        const profile = getProfile(fieldValue('setup-saved'));
        if (!owner) return adopt(profile);
        if (!profile?.ready) throw new Error('Test this model first.');
        return verified(profile);
      }
      case 'existing':
        return existingModels();
      case 'default':
        return adopt(getProfile(savedID));
      case 'voices':
        return voices();
      case 'mic':
        return micTest();
      case 'preview':
        return previewVoice();
      case 'load-voices':
        return loadVoices();
      case 'connect-voice':
        return connectVoice();
      case 'finish':
        return finish();
      case 'done':
        dismiss('done');
        return api.home();
      case 'link':
        return api.invite();
      case 'director': {
        sheet.addEventListener(
          'close',
          () => {
            if (api.current()?.me.id === entry.me.id) api.talk();
          },
          { once: true },
        );
        return dismiss('done');
      }
    }
  }

  globalThis.speechSynthesis?.addEventListener?.(
    'voiceschanged',
    () => {
      if (!live()) return;
      if (stage === 'welcome') txt('#setup-counts', scanCounts(), panel);
      if (stage === 'voice' && $('#setup-all-voices', panel)) {
        const value = fieldValue('setup-voice');
        drawVoices(value || preferredVoice(entry), Boolean(value));
      }
    },
    { signal },
  );
  if (owner) void scanOffice();
  welcome();
  if (owner) {
    if (!initial?.codex) void status();
  }
}

// One-use owner links are confined to this dialog and are never put into
// navigation history, the office snapshot or a persisted browser preference.
export function inviteDevice(api) {
  if (!api.current()?.me.owner) return;
  const controller = new AbortController();
  const { signal } = controller;
  let expiry;
  api.open(
    'Link my device',
    h`<div class="setup-invite stack">
    <p>Create a one-use link for a device you own on the same network. Anyone who uses it gets full owner access to your rooms, settings and decisions.</p>
    <form class="stack">
      ${field('device-name', 'Device name', 'My device', { required: true, placeholder: 'My phone' })}
      <small>The link expires in five minutes. Use Pair a device to share only selected rooms.</small>
      <button type="submit" class="btn solid">Create owner link ${icon('arrow', 17)}</button>
    </form>
  </div>`,
    false,
    () => {
      controller.abort();
      clearTimeout(expiry);
      for (const field of $$('.setup-invite textarea', api.root)) field.value = '';
    },
  );
  const root = $('.setup-invite', api.root);
  const issue = (text) => txt('#sheet-error', text, api.root);
  $('form', root).addEventListener(
    'submit',
    async (event) => {
      event.preventDefault();
      const send = $('button[type=submit]', root);
      if (send.disabled) return;
      const name = $('input', root).value.trim();
      if (!name || name.length > 80) return issue('Use a device name of up to 80 characters.');
      send.disabled = true;
      issue('');
      try {
        const invitation = await api.post('setup/invite', { name }, signal);
        if (signal.aborted || !api.root.open) return;
        const validFor = Math.min(Date.parse(invitation.expires) - Date.now(), 5 * 60 * 1000);
        if (!/^agency:\/\/connect#[A-Za-z0-9_-]+$/.test(invitation.link) || !(validFor > 0))
          throw new Error('This link is unavailable or expired. Create a new one.');
        if (invitation.webLink) {
          let web;
          try {
            web = new URL(invitation.webLink);
          } catch {
            throw new Error('Invalid browser link.');
          }
          if (
            web.protocol !== 'https:' ||
            web.username ||
            web.password ||
            web.search ||
            !/^#pair=[A-Za-z0-9_-]+$/.test(web.hash)
          )
            throw new Error('Invalid browser connection. Check your host settings.');
        }
        const share = (id, label, value) => h`<div class="setup-share stack">
        <label class="field"><span>${label}</span><textarea rows="2" name="${id}" readonly spellcheck="false" autocomplete="off">${value}</textarea></label>
        <div class="actions">
          <button type="button" class="btn soft" data-link="copy">${icon('copy', 16)} Copy link</button>
          ${navigator.share && h`<button type="button" class="btn soft" data-link="share">${icon('upRight', 16)} Share</button>`}
        </div>
      </div>`;
        mount(
          root,
          h`<p>Paste this link into Agency on <strong>${name}</strong>. Keep it private. It grants full owner access and expires at ${new Date(invitation.expires).toLocaleTimeString()}.</p>
        ${share('agency-link', 'Agency app', invitation.link)}
        ${
          invitation.webLink
            ? share('browser-link', 'Browser over HTTPS', invitation.webLink)
            : h`<small>Browsers need a trusted HTTPS host. Use the native app for a private certificate.</small>`
        }
        <div role="status" id="setup-link-status"></div>`,
        );
        $('textarea', root).focus();
        expiry = setTimeout(() => {
          mount(
            root,
            h`<p role="status">This owner link has expired. Close this window to create another.</p>`,
          );
        }, validFor);
      } catch (e) {
        if (!signal.aborted) {
          issue(e.message);
          send.disabled = false;
        }
      }
    },
    { signal },
  );
  root.addEventListener(
    'click',
    async (event) => {
      const button = event.target.closest('[data-link]');
      if (!button) return;
      const target = $('textarea', button.closest('.setup-share'));
      issue('');
      try {
        if (button.dataset.link === 'share') await navigator.share({ title: 'Agency', text: target.value });
        else {
          await navigator.clipboard.writeText(target.value);
          txt('#setup-link-status', 'Copied. Paste it only on your own device.', root);
        }
      } catch (e) {
        if (e.name === 'AbortError' || signal.aborted) return;
        target.select();
        issue('Copy the selected link manually.');
      }
    },
    { signal },
  );
}

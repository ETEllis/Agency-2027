import { $, $$, byID, h, icon, mount, select, field, txt, human } from './ui.js';
import { hosting } from './hosting.js';
import { contactSetup } from './contact-setup.js';
import { providers, newId } from './settings.js';
import { namedProvider, suggestedVoice, starterSize, voiceCatalog } from './setup-choices.js';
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

export function browserSignInLink(value) {
  try {
    const url = new URL(value);
    const one = (field) => url.searchParams.getAll(field).length === 1 && url.searchParams.get(field);
    if (
      !value.startsWith('https://auth.openai.com/api/accounts/authorize?') ||
      url.origin !== 'https://auth.openai.com' ||
      url.username ||
      url.password ||
      url.hash ||
      ![
        'client_id',
        'response_type',
        'code_challenge_method',
        'redirect_uri',
        'state',
        'nonce',
        'ext_agent_host_id',
        'code_challenge',
        'resource',
      ].every(one) ||
      url.searchParams.get('resource') !== 'https://api.openai.com/v1' ||
      url.searchParams.get('response_type') !== 'code' ||
      url.searchParams.get('code_challenge_method') !== 'S256' ||
      !/^(dynamic_agent_client|oaiapp_[A-Za-z0-9_-]+)$/.test(url.searchParams.get('client_id')) ||
      url.pathname !== '/api/accounts/authorize'
    )
      return '';
    const redirect = url.searchParams.get('redirect_uri');
    const callback = new URL(redirect);
    if (!(Number(callback.port) > 0) || redirect !== 'http://127.0.0.1:' + callback.port + '/auth/callback')
      return '';
    return url.href;
  } catch {
    return '';
  }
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
const builtIn = (provider) => ['starter', 'apple'].includes(provider);
const loopback = () => ['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname);
const providerName = (id) => providers.find(([key]) => key === id)?.[1] || id;

export function onHost(provider, baseURL) {
  if (provider === 'codex') return false;
  if (builtIn(provider)) return !baseURL;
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
      !result.onDevice ||
      (builtIn(service.provider) && service.live && !service.baseURL) ||
      (service.method !== 'local' && !onHost(service.provider, service.baseURL)),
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
  let starter,
    selectedStarterID = '',
    starterTimer,
    starterGeneration = 0,
    openAfterInstall = false,
    lookupTimer,
    lookup,
    voiceDraft,
    loginGeneration = 0;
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
  function cancelLookup() {
    clearTimeout(lookupTimer);
    lookup?.abort();
    lookup = null;
    voiceDraft = null;
  }
  function teardown() {
    cancelLookup();
    clearTimeout(starterTimer);
    clearTimeout(poll);
    controller.abort();
    stopMic();
    stopSound();
    sheet.classList.remove('studio-setup');
    delete sheet.dataset.setupStep;
    delete sheet.dataset.setupStage;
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
      if (id === 'setup-starter') {
        selectedStarterID = fieldValue(id);
        drawRecommendation();
        $('[name=setup-starter]', panel)?.focus({ preventScroll: true });
        return;
      }
      if (id === 'setup-account') {
        const service = byID(scannedServices(scan), fieldValue(id));
        if (service && namedProvider(service)) perform(() => openProvider(service));
        return;
      }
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
      const id = event.target.name;
      if (['setup-key', 'setup-url'].includes(id)) {
        savedID = '';
        models = [];
        $('#setup-models', panel)?.replaceChildren();
        queueLookup('model');
      }
      if (id === 'voice-token') queueLookup('voice');
    },
    { signal },
  );
  panel.addEventListener(
    'submit',
    (event) => {
      event.preventDefault();
      if (stage === 'model')
        perform(() => ($('#setup-models select,#setup-manual', panel) ? saveProfile() : discover()));
      if (stage === 'voice' && !busy) queueLookup('voice', 0);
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
    clearTimeout(starterTimer);
    openAfterInstall = false;
    cancelLookup();
    stopMic();
    stopSound();
    feedback('');
    txt('#sheet-error', '', sheet);
    stage = name;
    sheet.dataset.setupStep = String(step);
    sheet.dataset.setupStage = name;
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

  function permission() {
    if (!api.current().localOnly) return '';
    return h`<div class="setup-permission"><p>Online services are off. Allow them for this office to use your account. Work you send later may incur charges.</p>
      ${button('allow', 'Allow online services', 'soft', 'lock')}</div>`;
  }

  async function enableHosted() {
    if (!owner || !live()) return;
    if (api.current().localOnly) await api.action('localOnly', { enabled: false });
    if (!live() || api.current().localOnly) return;
    $('.setup-permission', panel)?.remove();
    if (stage === 'sign-in') return choose('chatgpt');
    if (stage === 'voice') return queueLookup('voice', 0);
    if (stage === 'model') {
      if (fieldValue('setup-key')) return queueLookup('model', 0);
      if (source?.configured || fieldValue('setup-provider') === 'codex') return discover();
    }
  }

  function scanCounts() {
    if (scanError) return scanError;
    if (!scan) return 'Checking this office for models and voices…';
    const count = scannedServices(scan).reduce((n, s) => n + (s.models?.length || 0), 0);
    const voices = (scan.voices || []).reduce((n, s) => n + (s.voices?.length || 0), deviceVoices().length);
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
    const generation = starterGeneration;
    const probe = setTimeout(() => {
      if (live() && stage === 'welcome' && generation === starterGeneration && !starter) void checkStarter();
    }, 750);
    const activeScan = get('setup/scan')
      .then((data) => {
        if (!live()) return;
        scan = data;
        if (generation === starterGeneration && data.starter && starter?.state !== 'installing')
          starter = data.starter;
      })
      .catch(() => {
        scanError = 'We couldn’t check your connections. Try again in Advanced or choose an account.';
        if (live() && !starter) void checkStarter();
      })
      .finally(() => {
        clearTimeout(probe);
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
    const accounts = services.filter(namedProvider);
    mount(
      $('#setup-providers', panel),
      accounts.length
        ? h`<label class="setup-picker">${icon('model', 20)}
        <select name="setup-account" aria-label="Use another provider">
          <option value="">Use another provider</option>
          ${accounts.map((s) => h`<option value="${s.id}">${s.name}${s.configured ? ' · Connected' : ''}</option>`)}
        </select>${icon('down', 17)}</label>`
        : !scanning && row('provider', 'Use another provider', 'Connect with an API key', 'model'),
    );
    drawRecommendation();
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
    if (profile?.effort && selector.options && [...selector.options].some((o) => o.value === profile.effort))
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

  function recommendation() {
    const state = api.current();
    const services = scannedServices(scan);
    const selectable = eligible(state).filter((p) => {
      if (!p.ready) return false;
      if (p.provider === 'starter') return !starter || starter.state === 'ready';
      if (owner && p.local && scanning && !scan && !builtIn(p.provider)) return false;
      if (p.local && /(:cloud|-cloud|@cloud|embed)/i.test(p.model)) return false;
      const service = services.find(
        (s) => s.provider === p.provider && (s.profileID === p.id || s.baseURL === p.baseURL),
      );
      if (p.local && scan && (!service || service.live === false)) return false;
      if (service?.live && !byID(service.models, p.model)) return false;
      return true;
    });
    const saved = byID(selectable, state.defaultModel) || selectable.find((p) => p.local);
    if (saved) return { profile: saved };
    // Only fresh, free loopback models can be proposed for a first connection.
    for (const service of services) {
      if (
        builtIn(service.provider) ||
        service.method !== 'local' ||
        !service.configured ||
        service.live === false ||
        !onHost(service.provider, service.baseURL)
      )
        continue;
      const item = service.models?.find((m) => m.id && !/(:cloud|-cloud|@cloud|embed)/i.test(m.id));
      if (item) return { service, item };
    }
    if (selectable.length) return { profile: selectable[0] };
    return null;
  }

  function localVoice() {
    const preferred = preferredVoice(entry);
    const saved = prefs?.voice;
    if (
      !preferred &&
      saved &&
      saved !== 'local:default' &&
      (voiceProvider(saved) === 'local' ||
        (!api.current().localOnly && byID(prefs.providers, voiceProvider(saved))?.ready))
    )
      return null;
    return suggestedVoice(deviceVoices(), preferred);
  }

  function starterOptions() {
    return (starter?.choices || []).filter((item) => item.id && item.name);
  }
  function selectedStarter() {
    const choices = starterOptions();
    const option =
      byID(choices, selectedStarterID) ||
      byID(choices, starter?.id) ||
      choices.find((item) => item.state !== 'unavailable');
    if (!option) return starter;
    if (starter.state === 'failed' && (!starter.id || starter.id === option.id))
      return { ...option, state: 'failed', detail: starter.detail };
    return option;
  }
  function starterPane(primary, voiceLine) {
    const current = selectedStarter();
    if (!current || current.state === 'unavailable') return '';
    const choices = starterOptions();
    const installed = ['installed', 'ready'].includes(current.state);
    const title = installed
      ? 'Use this model'
      : current.state === 'failed'
        ? /paused/i.test(current.detail)
          ? 'Resume download'
          : 'Retry download'
        : 'Download free model';
    const offer = h`<div class="setup-start">
      ${primary && h`<p>Run your Director privately with a free model. One download, no account needed.</p>`}
      ${
        choices.length > 1
          ? h`<label class="setup-picker setup-model-picker">
          ${icon('model', 18)}
          <select name="setup-starter" aria-label="Free local model">
            ${choices.map(
              (option, i) => h`<option value="${option.id}" ${option.id === current.id && h`selected`}
              ${option.state === 'unavailable' && h`disabled`}>${option.name}${
                ['ready', 'installed'].includes(option.state)
                  ? ' · Installed'
                  : option.state === 'unavailable'
                    ? ' · Unavailable'
                    : i === 0
                      ? ' · Suggested'
                      : ' · ' + starterSize(option.bytes)
              }</option>`,
            )}
          </select>${icon('down', 16)}
        </label>`
          : h`<strong>${current.name || 'Local model'}</strong>`
      }
      ${current.state !== 'failed' && current.detail && h`<small>${current.detail}</small>`}
      ${current.state === 'failed' && h`<small role="alert">${current.detail || 'The download didn’t finish. Please try again.'}</small>`}
      ${primary && voiceLine}
      ${button(
        'install',
        title + (!installed && starterSize(current.bytes) ? ' · ' + starterSize(current.bytes) : ''),
        primary ? 'solid' : 'soft',
        installed ? 'arrow' : 'download',
      )}
    </div>`;
    return primary
      ? offer
      : h`<details class="setup-alternative" ${selectedStarterID && h`open`}>
      <summary>${installed ? 'Other local models' : 'Free local models'}</summary>${offer}</details>`;
  }

  function drawRecommendation() {
    const box = $('#setup-recommendation', panel);
    if (!box) return;
    const choice = recommendation();
    const device = localVoice();
    const hostVoice = byID(scan?.voices, 'local');
    const savedService = byID(prefs?.providers, voiceProvider(prefs?.voice));
    const savedVoice =
      byID(library, prefs?.voice) || byID(byID(scan?.voices, savedService?.id)?.voices, prefs?.voice);
    const useSaved =
      !device && savedService?.ready && (savedService.id === 'local' || !api.current().localOnly);
    const voice =
      device?.name ||
      (useSaved && (savedVoice?.name || (savedService.id !== 'local' && 'Saved voice'))) ||
      (hostVoice?.ready && 'System voice');
    const voiceLine =
      voice &&
      h`<small class="setup-voice-label">${icon('wave', 16)}${voice} · ${useSaved && savedService.id !== 'local' ? savedService.name : 'Offline voice'}</small>`;
    const ready = choice?.profile;
    const connected = scannedServices(scan).find((s) => s.configured && namedProvider(s));
    const linked = codex?.signedIn || connected;
    const free = ['available', 'installed', 'failed'].includes(selectedStarter()?.state);
    const online = ready && !ready.local;
    const titleText = ready ? 'Your office is ready.' : 'Meet your Director.';
    txt('#setup-greeting', titleText, panel);
    const row = $('#setup-account', panel);
    if (row) row.hidden = Boolean(!choice && codex?.signedIn && starter?.state !== 'installing');
    const connectedName = codex?.signedIn ? 'ChatGPT' : connected?.name;
    if (starter?.state === 'installing') {
      const total = starter.bytes;
      const received = Math.max(0, starter.received || 0);
      const percent = total > 0 && Math.min(100, Math.floor((100 * received) / total));
      mount(
        box,
        h`<div class="setup-start">
        <p role="status">${percent === 100 ? 'Preparing your model…' : 'Downloading ' + (starter.name || 'your model') + '…'}</p>
        <progress aria-label="Download progress" ${total > 0 && h`max="${total}" value="${received}"`}></progress>
        <small>${total > 0 ? percent + '% · ' + (starterSize(received) || '0 MB') + ' of ' + starterSize(total) : 'Preparing your download…'}</small>
        ${starter.choices?.length > 0 && button('pause-install', 'Pause download', 'soft', 'pause')}
      </div>`,
      );
      scheduleStarterCheck();
      return;
    }
    if (choice) {
      const name = ready?.name || choice.item.name || choice.item.id;
      mount(
        box,
        h`<div class="setup-start">
        <p>${
          online
            ? 'We’ll use your connected account. Your plan or usage charges apply.'
            : ready
              ? 'Your Director can work privately with the model already here.'
              : 'We found a local model. Agency will check it before opening your office.'
        }</p>
        <div class="setup-match">
          <strong>${icon(online ? 'check' : 'shield', 17)}${name}</strong>${voiceLine}
        </div>
        ${button('quick', ready ? 'Open my office' : 'Use this model', 'solid', 'arrow')}
        ${(free || starterOptions().length > 1) && starterPane(false)}
      </div>`,
      );
    } else if (linked) {
      mount(
        box,
        h`<div class="setup-start">
        <p>You’re connected to ${connectedName}. Choose what you’d like to use with your Director.</p>
        ${voiceLine}
        ${button('linked', 'Continue with ' + connectedName, 'solid', 'arrow')}
        ${free && starterPane(false)}
      </div>`,
      );
    } else if (free) {
      mount(box, starterPane(true, voiceLine));
    } else if (starter?.state === 'ready') {
      mount(
        box,
        h`<div class="setup-start"><p>${starter.name || 'Your local model'} is ready.</p>
        ${voiceLine}${button('starter-ready', 'Open my office', 'solid', 'arrow')}</div>`,
      );
    } else if (!scan && scanning) {
      mount(
        box,
        h`<p class="setup-search" role="status">${icon('search', 18)}Looking for your models, accounts and voices…</p>`,
      );
    } else {
      mount(
        box,
        h`<p>${scanError || starter?.detail || 'Connect an account to give your Director a model. You can change it at any time.'}</p>`,
      );
    }
  }

  function scheduleStarterCheck() {
    clearTimeout(starterTimer);
    starterTimer = setTimeout(() => checkStarter(true), 1100);
  }

  async function checkStarter(polling = false) {
    const generation = starterGeneration;
    try {
      const result = await get('setup/starter');
      if (!live() || generation !== starterGeneration || stage !== 'welcome') return;
      await updateStarter(result);
    } catch (e) {
      if (!live() || generation !== starterGeneration || stage !== 'welcome' || !polling) return;
      starter = null;
      mount(
        $('#setup-recommendation', panel),
        h`<p>We lost track of the download.</p>
        ${button('check-download', 'Check progress', 'solid', 'refresh')}`,
      );
    }
  }

  async function updateStarter(result) {
    if (!live() || !result?.state || stage !== 'welcome') return;
    starter = { ...result, choices: result.choices || starter?.choices };
    if (result.state === 'ready') {
      await api.refresh(true);
      if (!live() || stage !== 'welcome') return;
      if (openAfterInstall) {
        openAfterInstall = false;
        return quickStart(getProfile(result.profileID || 'starter'));
      }
    }
    drawRecommendation();
  }

  async function installStarter() {
    const option = selectedStarter();
    if (!owner || !option || starter?.state === 'installing' || option.state === 'unavailable') return;
    if (option.state === 'ready' && getProfile(option.profileID)?.ready)
      return quickStart(getProfile(option.profileID));
    starterGeneration++;
    clearTimeout(starterTimer);
    feedback(option.state === 'installed' ? 'Preparing your model…' : 'Starting the download…');
    const result = await post('setup/starter', option.id ? { id: option.id } : {});
    if (!live()) return;
    feedback('');
    openAfterInstall = true;
    await updateStarter(result);
  }

  async function quickStart(profile) {
    if (!profile?.ready || !byID(eligible(api.current()), profile.id))
      throw new Error('This model isn’t ready. Check again or choose another one.');
    const device = localVoice();
    if (owner && api.current().defaultModel !== profile.id) {
      const shouldFollow =
        $('[name=setup-director]', panel)?.checked ??
        (!prefs?.fast || prefs.fast === api.current().defaultModel || !getProfile(prefs.fast)?.ready);
      await api.action('defaultModel', { model: profile.id });
      if (!live()) return;
      if (shouldFollow) await post('voice/settings', { fast: profile.id });
    }
    if (!live()) return;
    if (device) chooseDeviceVoice(entry, device.id);
    api.selectModel(profile.id);
    dismiss('done');
    api.home();
  }

  function welcome() {
    savedID = '';
    source = null;
    models = [];
    const existing = eligible(api.current());
    display(
      'welcome',
      h`<div class="setup-view" aria-hidden="true"></div>
      <div class="setup-title"><h3 id="setup-greeting" tabindex="-1">Meet your Director.</h3></div>
      <div id="setup-recommendation" class="setup-fields"></div>
      ${!owner && !active()?.ready && h`<p>Ask the owner to connect a model for this office. You can still try a voice on this device.</p>`}
      <div class="setup-list">
        ${
          owner &&
          h`<div id="setup-account">
          ${button('chatgpt', accountLabel(), 'soft', codex?.signedIn ? 'check' : 'upRight', !codex)}
        </div>
        <div id="setup-providers"></div>`
        }
        ${row('voices', owner ? 'Choose a voice' : 'Check this device', owner ? 'Device voices, ElevenLabs and Fish Audio' : 'Try your microphone and spoken replies', 'wave')}
        ${owner && row('contacts', 'Set up Contact Desk', 'Email, texts and calls', 'room')}
        ${owner && row('away', 'Keep working while I’m away', 'Private network or an always-on office', 'clock')}
        ${!owner && existing.length > 0 && row('existing', 'Select a local model', active()?.name, 'check')}
      </div>
      ${
        owner &&
        h`<details class="setup-advanced"><summary>Advanced</summary>
        <div class="setup-fields" id="setup-detected"></div>
        ${row('provider', 'Custom connection', 'Set an address or enter a model ID', 'model')}
        ${!scan?.onDevice && row('local', 'Local services', 'Ollama, LM Studio or MLX', 'screen')}
        ${existing.length > 0 && row('existing', 'Saved models', active()?.name, 'check')}
      </details>`
      }`,
    );
    if (owner) {
      drawChoices();
      if (codex) updateAccount();
    } else if (active()?.ready) drawRecommendation();
  }

  async function status() {
    const generation = ++loginGeneration;
    try {
      const reply = await get('setup');
      if (generation !== loginGeneration || !live() || !['welcome', 'sign-in'].includes(stage)) return;
      codex = reply.codex;
      accountError = '';
      if (stage === 'sign-in' && codex.signedIn && !busy) return perform(() => choose('chatgpt'));
      if (stage === 'sign-in') signInPage();
      else if (stage === 'welcome') updateAccount();
    } catch {
      if (generation !== loginGeneration || !live() || !['welcome', 'sign-in'].includes(stage)) return;
      codex = { available: false };
      accountError = 'Couldn’t check this host. Retry or choose another provider.';
      if (stage === 'sign-in') signInPage();
      else updateAccount();
    }
  }

  function updateAccount() {
    const area = $('#setup-account', panel);
    if (!area) return;
    const c = $('button', area);
    c.disabled = !codex;
    mount(c, h`${icon(codex?.signedIn ? 'check' : 'upRight', 17)}${accountLabel()}`);
    const advanced = $('.setup-advanced', panel);
    $('[data-setup=logout]', panel)?.remove();
    if (codex?.browser && loopback() && codex.signedIn && advanced) {
      const actions = document.createElement('div');
      mount(actions, button('logout', 'Sign out of ChatGPT', 'linkish', 'logout'));
      advanced.append(actions.firstElementChild);
    }
    drawRecommendation();
  }

  function signInPage() {
    if (codex?.signedIn) {
      display(
        'sign-in',
        h`${title('Signed in to ChatGPT', 'Use your plan with your Director.')}
        ${button('chatgpt', 'Continue with ChatGPT', 'solid', 'arrow')}
        ${button('back', 'Other connections', 'linkish', 'left')}`,
      );
      return;
    }
    if (['pending', 'starting'].includes(codex?.state)) {
      const browser = Boolean(codex.browser);
      const link = browser
        ? loopback() && !codex.userCode && browserSignInLink(codex.verificationUri)
        : verificationLink(codex.verificationUri);
      const waiting = codex.state === 'starting';
      const ready = !waiting && link && (browser || codex.userCode);
      if (
        stage !== 'sign-in' ||
        !$('#setup-login', panel) ||
        $('#setup-login a', panel)?.href !== (link || undefined) ||
        $('#setup-login code', panel)?.textContent !== (codex.userCode || undefined)
      ) {
        display(
          'sign-in',
          h`${title('Sign in with ChatGPT', ready ? (browser ? 'Finish signing in with OpenAI in the other tab. If it didn’t open, use the link below.' : 'Enter this one-time code on OpenAI’s sign-in page. Keep it private.') : waiting ? 'Opening OpenAI sign-in…' : 'Finish signing in on the device that started this request.')}
          <div id="setup-login">${
            ready &&
            h`${!browser && h`<code>${codex.userCode}</code>`}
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

  function queueLookup(kind, delay = 380) {
    cancelLookup();
    feedback('');
    txt('#sheet-error', '', sheet);
    const voice = kind === 'voice';
    const id = voice && fieldValue('setup-speaker');
    const key = fieldValue(voice ? 'voice-token' : 'setup-key');
    if (voice) $('#setup-voice-results', panel)?.replaceChildren();
    if (key?.trim().startsWith('abl_') && (voice || source?.id !== 'refuseless')) {
      return fail('This looks like a Refuseless key. Choose Refuseless under models to use it.');
    }
    if (!owner || !live() || api.current().localOnly) return;
    if (voice) {
      if (!['elevenlabs', 'fish', 'openai'].includes(id)) return;
      if (!key && !byID(prefs.providers, id)?.configured) return;
    } else if (!namedProvider(source) || !key) return;
    // Never put the key into the DOM, a URL, storage or a retry log. The
    // request can be interrupted even after the server has started replying.
    const current = (lookup = new AbortController());
    lookupTimer = setTimeout(async () => {
      if (!live() || current.signal.aborted || api.current().localOnly) return;
      try {
        if (voice) await readVoiceDraft(id, key, current.signal);
        else await discover(current.signal);
      } catch (e) {
        if (!live() || current.signal.aborted) return;
        if (voice && [404, 405].includes(e.status)) {
          feedback('');
          mount(
            $('#setup-voice-results', panel),
            h`<small>This office needs to save a key before it can list voices.</small>
            ${button('legacy-voice', 'Save key and load voices', 'soft', 'lock')}`,
          );
          return;
        }
        fail(
          voice
            ? 'We couldn’t load these voices. Check the key or choose another library.'
            : 'We couldn’t load these models. Check your key or try again in Advanced.',
        );
      }
    }, delay);
  }

  async function openProvider(service) {
    if (!owner || !service) return;
    modelForm(service.provider, service);
    if (service.method === 'local') return discover();
    if (!service.configured || api.current().localOnly || !namedProvider(service)) return;
    if (service.live && service.models?.length) {
      models = service.models;
      return modelOptions();
    }
    return discover();
  }

  function modelForm(provider, service = null) {
    if (!owner) return;
    source = service;
    savedID = '';
    models = [];
    const codex = provider === 'codex';
    const local = localProviders.includes(provider);
    const automatic = namedProvider(service);
    const choices = providers.filter(([id]) => id !== 'codex' && localProviders.includes(id) === local);
    const controls = h`<div class="setup-inline">
      ${button('discover', 'Find models', 'soft', 'search')}
      ${!codex && button('manual', 'Enter model ID', 'linkish')}
    </div>`;
    const key =
      service &&
      field('setup-key', service.name + ' API key', '', {
        type: 'password',
        autocomplete: 'new-password',
        placeholder: service.configured ? 'Use saved key or paste a new one' : 'Paste your key here',
        hint: automatic
          ? 'We’ll check the models available to this key. Nothing is saved until you choose Save and test.'
          : '',
      });
    display(
      'model',
      h`${title(
        service?.name || (codex ? 'Your ChatGPT plan' : local ? 'Find a local model' : 'Custom connection'),
        automatic
          ? 'Choose how you’d like your Director to work.'
          : service
            ? service.baseURL || service.detail
            : codex
              ? 'Choose a model from your account. You can leave reasoning on Automatic.'
              : local
                ? 'Choose an installed model or enter a service address.'
                : 'Use your provider’s key and address. API billing is separate from ChatGPT.',
      )}
      <form class="setup-fields" autocomplete="off">
        ${
          service
            ? h`<input type="hidden" name="setup-provider" value="${service.provider}">
            <input type="hidden" name="setup-url" value="${service.baseURL}">
            ${accountPage(service)}
            ${service.method === 'api' && key}`
            : codex
              ? h`<input type="hidden" name="setup-provider" value="codex">`
              : h`${select('setup-provider', 'Provider', choices, provider)}
            ${field('setup-url', 'Base URL', '', { type: 'url', required: provider === 'compatible', placeholder: provider === 'compatible' ? 'https://your-host.example/v1' : 'Use provider default', hint: 'Use HTTPS for remote services. Keep credentials out of URLs.' })}
            ${field('setup-key', 'API key', '', { type: 'password', autocomplete: 'new-password', placeholder: local ? 'Optional' : 'Use a saved key or enter one' })}`
        }
        ${!local && permission()}
        <div class="setup-fields" id="setup-models"></div>
        ${automatic || codex ? h`<details class="setup-advanced"><summary>Advanced</summary>${controls}</details>` : controls}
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
    if (
      fieldValue('setup-key')?.trim().startsWith('abl_') &&
      (provider !== 'compatible' || baseURL.replace(/\/$/, '') !== 'https://api.refuseless.com/v1')
    ) throw new Error('Choose Refuseless to use this key.');
    if (scan?.onDevice && !builtIn(provider) && onHost(provider, baseURL))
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
    mount(
      $('#setup-efforts', panel),
      choices.length > 1
        ? select(
            'setup-effort',
            'Reasoning',
            choices,
            'auto',
            model.source === 'adapter' ? 'Suggested settings. Check support when you test the model.' : '',
          )
        : h`<input type="hidden" name="setup-effort" value="auto"><small>Reasoning uses the model’s default.</small>`,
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

  async function discover(requestSignal = signal) {
    if (requestSignal === signal) cancelLookup();
    const input = connection();
    if (
      requestSignal !== signal &&
      (!namedProvider(source) ||
        input.provider !== source.provider ||
        input.baseURL !== (source.baseURL || '') ||
        api.current().localOnly)
    )
      return;
    if (source?.method === 'api' && !source.configured && !input.key && !savedID)
      throw new Error('Paste your API key first.');
    if ($('.setup-permission', panel) && api.current().localOnly)
      throw new Error('Allow online services to check this account.');
    if (savedID && !input.key) input.profileID = savedID;
    if (!onHost(input.provider, input.baseURL) && !(await allowHosted())) return;
    if (!live()) return;
    feedback('Reading available models…');
    const found = await api.post('setup/catalog', input, requestSignal);
    if (
      !live() ||
      requestSignal.aborted ||
      stage !== 'model' ||
      input.key !== fieldValue('setup-key') ||
      (api.current().localOnly && !onHost(input.provider, input.baseURL))
    )
      return;
    models = found.models || [];
    if (!models.length) {
      if (input.provider !== 'codex' && !namedProvider(source)) modelOptions(true);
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

  async function testProfile(profile, preapproved = false, quick = false) {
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
    return quick ? quickStart(checked) : verified(checked);
  }

  async function saveProfile(quick = null) {
    cancelLookup();
    const service = quick?.service || source;
    const input = quick
      ? {
          provider: service.provider,
          baseURL: service.baseURL,
          profileID: service.profileID,
        }
      : connection();
    const id = quick?.item.id || fieldValue('setup-model');
    if (!id) throw new Error('Choose a model or enter its exact ID.');
    const selected = quick?.item || ($('#setup-manual', panel) ? null : byID(models, id));
    const request = quick ? 'auto' : fieldValue('setup-effort');
    const effort = effortChoices(selected, input.provider).some(([v]) => v === request) ? request : 'auto';
    const local = onHost(input.provider, input.baseURL) && !/(:cloud|-cloud|@cloud)/i.test(id);
    const current = matchProfile(service, selected);
    if (
      service &&
      !service.configured &&
      service.method === 'api' &&
      !input.key &&
      !input.profileID &&
      !savedID
    ) {
      if (stage === 'welcome') return modelForm(service.provider, service);
      throw new Error('Enter your provider API key first.');
    }
    if (
      current &&
      !input.key &&
      (current.effort === effort ||
        (effort === 'auto' && ['', 'inherit', 'auto'].includes(current.effort || '')))
    ) {
      if (!local && !(await allowHosted())) return;
      if (current.ready) return quick ? quickStart(current) : verified(current);
      return testProfile(current, false, Boolean(quick));
    }
    if (
      !(await costConsent(
        (namedProvider(service) && service.name) || input.baseURL || providerName(input.provider),
        local,
      )) ||
      !live()
    )
      return;
    const profile = {
      id: savedID || 'setup-' + newId(),
      provider: input.provider,
      model: id,
      name:
        (service?.name || (input.provider === 'codex' ? 'ChatGPT' : providerName(input.provider))) +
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
    feedback('Saving your connection…');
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
    await testProfile(getProfile(result.id), true, Boolean(quick));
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
      <details class="setup-advanced"><summary>Connection details</summary>
      <dl class="setup-facts">
        <div><dt>Connection</dt><dd>${profile.local ? 'On this host' : 'Hosted'}</dd></div>
        <div><dt>Reasoning</dt><dd>${actual === 'unsupported' ? 'Provider default' : effortChoices(byID(models, profile.model), profile.provider).find(([v]) => v === actual)?.[1] || human(actual || 'default')}</dd></div>
        ${profile.context > 0 && h`<div><dt>Context</dt><dd>${profile.context.toLocaleString()} tokens</dd></div>`}
      </dl>
      <label class="check"><input type="checkbox" name="setup-director" checked>
        <span>Use for the Director too</span></label></details>
      <p>Use this model for new briefs. Work in progress keeps its current model.</p>
      ${!profile.local && h`<small>Hosted conversations need your approval. Keep a local Director for hands-free turns.</small>`}
      ${button('verified-use', 'Open my office', 'solid', 'arrow')}
      ${button('default', 'Choose a voice first', 'soft', 'wave')}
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
      h`${title('Hear your Director', 'Checking your voices…')}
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
          name: p.id === 'local' ? 'Office voices' : p.name,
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
          ? 'Use a voice on this device or connect a voice account.'
          : 'Check your microphone and preview the voices available on your host.',
      )}
      <div id="setup-all-voices"></div>
      <div id="setup-service" class="setup-fields"></div>
      <details class="setup-advanced"><summary>Microphone and advanced settings</summary>
      <div class="setup-fields">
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
      </div></details>
      <div class="setup-inline">${button('back', 'Back', 'linkish', 'left')}
        ${button('finish', owner ? 'Save and continue' : 'Continue', 'solid', 'arrow')}</div>`,
      2,
    );
    drawVoices(preferredVoice(entry) || (prefs.voice === 'local:default' && localVoice()?.id) || prefs.voice);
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
      existing || service ? preferred : localVoice()?.id || byID(library, 'local:default')?.id || '';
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
        ${owner && h`<optgroup label="Voice accounts">${all.filter((g) => ['elevenlabs', 'fish', 'openai'].includes(g.id)).map((g) => h`<option value="connect:${g.id}" ${selected === 'connect:' + g.id && h`selected`}>${g.configured ? 'Browse ' : 'Connect '}${g.name}</option>`)}</optgroup>`}
      </select></label>`,
    );
    if (!preserve) voiceFields(service?.id || voiceProvider(selected));
  }

  function voiceFields(id) {
    cancelLookup();
    const p = byID(voiceGroups, id);
    stopSound();
    feedback('');
    txt('#sheet-error', '', sheet);
    const device = id === 'device';
    const selected = byID(library, fieldValue('setup-voice'));
    const needsLink =
      owner &&
      id !== 'local' &&
      !device &&
      (!selected || !p?.configured || !p?.ready || p?.source === 'library');
    $('[data-setup=finish]', panel).hidden = Boolean(needsLink);
    mount(
      $('#setup-service', panel),
      h`<input type="hidden" name="setup-speaker" value="${id}">
      ${device && h`<small>This voice works offline on this device.</small>`}
      ${p?.source === 'library' && h`<small>We’ll check this saved voice with ${p.name} before playback.</small>`}
      ${
        needsLink &&
        h`<form class="setup-fields" autocomplete="off">
          ${accountPage(p)}
          ${field('voice-token', p.name + ' API key', '', {
            type: 'password',
            autocomplete: 'new-password',
            placeholder: p.configured ? 'Use saved key or paste a new one' : 'Paste your key here',
            hint: 'We’ll look up your voices and speech models. You decide whether to save the key.',
          })}
          ${permission()}
          <div id="setup-voice-results" class="setup-fields"></div>
        </form>`
      }
      ${
        !needsLink &&
        selected &&
        h`<div class="setup-sample">
        ${
          owner && id !== 'local' && p?.models?.length
            ? select(
                'setup-synthesis',
                'Speech model',
                p.models.map((m) => [m, m]),
                prefs.options?.[id]?.model,
              )
            : h`<small>${device ? 'This device' : p?.name}</small>`
        }
        ${button('preview', 'Preview', 'soft', 'play')}
      </div><div id="setup-preview"></div>`
      }
      ${!device && id === 'local' && !p?.tts && h`<p>Choose a device voice or connect another service for spoken replies.</p>`}`,
    );
    if (needsLink && p.configured) queueLookup('voice', 0);
  }

  async function readVoiceDraft(provider, key, signal) {
    const group = byID(voiceGroups, provider);
    if (!group) return;
    feedback('Finding your ' + group.name + ' voices…');
    const result = await voiceCatalog(
      provider,
      (cursor) => {
        if (!live() || api.current().localOnly) throw new Error('Online services are off.');
        return api.post('voice/catalog', { provider, key, ...(cursor && { cursor }) }, signal);
      },
      signal,
    );
    if (
      !live() ||
      signal.aborted ||
      fieldValue('setup-speaker') !== provider ||
      fieldValue('voice-token') !== key ||
      api.current().localOnly
    )
      return;
    if (!result.voices.length) {
      feedback('No voices were found in that account. Try a different library or a device voice.');
      return;
    }
    feedback('');
    voiceDraft = result;
    const choices = result.voices.map((v) => [
      v.id,
      (v.name || 'Unnamed voice') + (v.language ? ' · ' + v.language : ''),
    ]);
    const current = byID(result.voices, fieldValue('setup-voice')) || byID(result.voices, prefs.voice);
    mount(
      $('#setup-voice-results', panel),
      h`<small role="status">${result.voices.length} ${result.voices.length === 1 ? 'voice' : 'voices'} found</small>
      ${select('setup-voice-choice', group.name + ' voice', choices, current?.id)}
      ${
        result.models.length > 0 &&
        select(
          'setup-synthesis',
          'Speech model',
          result.models.map((m) => [m, m]),
          prefs.options?.[provider]?.model,
          result.detail,
        )
      }
      <small>Spoken replies use your ${group.name} account and may cost credits.</small>
      ${button('connect-voice', key ? 'Save key and use voice' : 'Use this voice', 'solid', 'check')}`,
    );
  }

  async function connectVoice(legacy = false) {
    if (!owner || api.current().localOnly) return;
    const id = fieldValue('setup-speaker');
    const group = byID(voiceGroups, id);
    const token = fieldValue('voice-token');
    const chosen = byID(voiceDraft?.voices, fieldValue('setup-voice-choice'));
    const version = fieldValue('setup-synthesis');
    if (!group || !['elevenlabs', 'fish', 'openai'].includes(id) || (!token && !group.configured)) return;
    if (
      !legacy &&
      (!chosen || voiceProvider(chosen.id) !== id || (version && !voiceDraft.models.includes(version)))
    )
      return;
    feedback('Saving your voice choice…');
    if (token) {
      await post('voice/key', { provider: id, key: token });
      if (!live()) return;
      $('[name=voice-token]', panel).value = '';
    }
    prefs = await get('voice/settings');
    if (!live()) return;
    const provider = byID(prefs.providers, id);
    if (!provider?.ready || api.current().localOnly)
      throw new Error('This voice service isn’t available. Check your connection.');
    Object.assign(group, provider);
    const inputs = prefs.providers.filter((p) => p.ready && p.stt);
    if (inputs.length)
      mount(
        $('#setup-recognition', panel),
        select(
          'setup-stt',
          'Speech recognition',
          inputs,
          fieldValue('setup-stt') || prefs.stt,
          'Hosted conversations need approval before you connect.',
        ),
      );
    if (legacy) return loadVoices();
    group.voices = voiceDraft.voices;
    if (voiceDraft.models.length) group.models = voiceDraft.models;
    group.source = 'provider';
    drawVoices(chosen.id);
    if (version) $('[name=setup-synthesis]', panel).value = version;
    await finish();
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
    const result = await voiceCatalog(
      service,
      (cursor) => get('voice/voices?' + new URLSearchParams({ provider: service, cursor })),
      signal,
    );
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
    const model = getProfile(api.selectedModel());
    if (owner && !model?.ready) {
      welcome();
      feedback('Voice saved. Choose how you’d like to start.');
      return;
    }
    remember('done');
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
      ${owner && button('link', 'Link my device', 'linkish', 'screen')}
      ${owner && button('away', 'Keep working while I’m away', 'linkish', 'clock')}`,
      3,
    );
  }

  async function choose(op) {
    switch (op) {
      case 'contacts':
        if (!owner) return;
        display('contacts', h`${title('Contact Desk', 'Give a room an address or a number. You control every reply.')}
          <div class="setup-fields" id="setup-contact"><p role="status">Checking your connections…</p></div>
          ${button('back', 'Back to setup', 'linkish', 'left')}`);
        return contactSetup($('#setup-contact', panel), api, signal);
      case 'away':
        if (!owner) return;
        display(
          'away',
          h`<div class="setup-hosting"></div>${button('back', 'Back to setup', 'linkish', 'left')}`,
        );
        hosting($('.setup-hosting', panel), api);
        $('.setup-hosting h2', panel)?.focus({ preventScroll: true });
        return;
      case 'pause-install': {
        if (!owner || starter?.state !== 'installing') return;
        openAfterInstall = false;
        starterGeneration++;
        clearTimeout(starterTimer);
        try {
          return await updateStarter(await post('setup/starter', { action: 'cancel' }));
        } finally {
          if (live() && stage === 'welcome' && starter?.state === 'installing') scheduleStarterCheck();
        }
      }
      case 'install':
        return installStarter();
      case 'check-download':
        return checkStarter(true);
      case 'starter-ready':
        await api.refresh(true);
        if (live()) return quickStart(getProfile(starter.profileID || 'starter'));
        return;
      case 'linked':
        if (codex?.signedIn) return choose('chatgpt');
        return openProvider(scannedServices(scan).find((s) => s.configured && namedProvider(s)));
      case 'quick': {
        const choice = recommendation();
        if (choice?.profile) return quickStart(choice.profile);
        if (!choice?.service || !owner) return drawRecommendation();
        return saveProfile(choice);
      }
      case 'verified-use':
        return quickStart(getProfile(savedID));
      case 'allow':
        return enableHosted();
      case 'logout':
        if (!owner || !codex?.browser || !codex.signedIn) return;
        if (
          !(await api.confirmAction(
            'Sign out of ChatGPT?',
            'This disconnects ChatGPT for this office.',
            'Sign out',
          )) ||
          !live()
        )
          return;
        loginGeneration++;
        codex = (await post('setup/login', { action: 'logout' })).codex;
        if (!live()) return;
        await api.refresh(true);
        if (!live()) return;
        scan = null;
        welcome();
        return scanOffice();
      case 'chatgpt':
        if (!owner || !codex) return;
        if (codex.signedIn) {
          modelForm('codex');
          if (!api.current().localOnly) return discover();
          return;
        }
        if (codex.browser && !loopback()) {
          display(
            'sign-in',
            h`${title('Sign in on your office computer', 'Open Agency on the computer running this office to sign in with ChatGPT.')}
            ${button('back', 'Other connections', 'linkish', 'left')}`,
          );
          return;
        }
        if (codex.available && !['apikey', 'other'].includes(codex.method) && api.current().localOnly) {
          display(
            'sign-in',
            h`${title('Sign in with ChatGPT', 'OpenAI will ask you to approve this connection.')}
            ${permission()}${button('back', 'Back', 'linkish', 'left')}`,
          );
          return;
        }
        if (
          codex.available &&
          !['apikey', 'other'].includes(codex.method) &&
          !['starting', 'pending'].includes(codex.state)
        ) {
          loginGeneration++;
          feedback('Starting sign-in…');
          codex = (await post('setup/login', { action: 'start' })).codex;
          if (!live()) return;
          const url =
            codex.browser && loopback() && !codex.userCode && browserSignInLink(codex.verificationUri);
          if (url && codex.state === 'pending') window.open(url, '_blank', 'noopener,noreferrer');
        }
        if (live()) signInPage();
        return;
      case 'retry-login':
        welcome();
        return status();
      case 'cancel-login':
        clearTimeout(poll);
        loginGeneration++;
        if (codex.state === 'starting' || codex.userCode || (codex.browser && codex.verificationUri)) {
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
        return openProvider(source);
      case 'provider':
        return modelForm('responses');
      case 'local':
        modelForm('ollama');
        return discover();
      case 'manual':
        cancelLookup();
        feedback('');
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
      case 'legacy-voice':
        return connectVoice(true);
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
      if (stage === 'welcome') {
        txt('#setup-counts', scanCounts(), panel);
        drawRecommendation();
      }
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
    void get('voice/settings')
      .then((settings) => {
        if (!live() || stage !== 'welcome' || prefs) return;
        prefs = settings;
        drawRecommendation();
      })
      .catch(() => {
        // Device speech is still available on an older office.
      });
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
      <details class="setup-advanced"><summary>Choose a network</summary>
        ${select(
          'device-network',
          'Connection',
          [
            ['', 'Automatic · private network or Wi-Fi'],
            ['vpn', 'VPN only'],
            ['lan', 'Same local network only'],
          ],
          '',
        )}
      </details>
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
        const network = $('[name=device-network]', root).value;
        const invitation = await api.post('setup/invite', { name, ...(network && { network }) }, signal);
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

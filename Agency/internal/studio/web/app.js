import {
  h,
  options,
  $,
  $$,
  mount,
  txt,
  byID,
  icon,
  btn,
  ib,
  field,
  area,
  select,
  submit,
  profileOptions,
  agentOptions,
  fragment,
  stamp,
  human,
  short,
  clamp,
  empty,
  sorted,
} from './ui.js';
import * as continuity from './continuity.js';
import * as files from './attachments.js';
import { repeatable, repeatForm, prepareRepeat, repeatData, approveRepeat } from './repeat.js';
import { addLocalMedia } from './local-media.js';
import { contacts } from './contacts.js';
import { patterns } from './patterns.js';
import { hosting } from './hosting.js';
import * as office from './office.js';
import * as settings from './settings.js';
import { tracePanel, traceEvent, traceKey, mapInteractions } from './trace.js';
import { voiceSettings, conversation } from './voice.js';
import { installPhoneRims } from './voice-band.js';
import { makeFeedback } from './feedback.js';
import {
  needsSetup,
  preferredModel,
  startSetup,
  eligible,
  inviteDevice,
  effortChoices,
  onHost,
  modelContext,
} from './setup.js';

const app = $('#app'),
  sheet = $('#sheet'),
  ask = $('#ask');
installPhoneRims(app);
const feedback = makeFeedback();
let reviewing = [];
const draft = { files: [], preset: 'director', brief: '', model: 'local', budget: 0 };
const play = { cursor: null, playing: false, compare: '', zoom: 1, x: 0, y: 0 };
let state,
  route = {},
  etag = '',
  connected = false;
let pollTimer,
  refreshing,
  generation = 0,
  delay = 1500,
  toastTimer,
  replayTimer,
  dialogCleanup,
  voiceCleanup,
  disconnectMap;
let pairing = '',
  launchTeam = '';
const pending = new Set();
const inFlight = new Set(),
  uncertain = new Map();
let pipe,
  feedTimer,
  dirty = false;
function disconnectFeed() {
  clearTimeout(feedTimer);
  feedTimer = null;
  pipe?.close();
  pipe = null;
  dirty = false;
}
// SSE signals an atomic snapshot change. Never construct a job or a decision from
// a partial event. ETag polling also covers reconnects and non-event mutations.
function connectFeed() {
  if (pipe || !state || document.hidden || !window.EventSource) return;
  const current = generation;
  pipe = new EventSource('/api/events?after=' + (state.events.at(-1)?.seq || 0));
  pipe.onmessage = ({ lastEventId }) => {
    if (!state || generation !== current || Number(lastEventId) <= Number(state.events.at(-1)?.seq || 0))
      return;
    dirty = true;
    if (feedTimer) return;
    feedTimer = setTimeout(async () => {
      feedTimer = null;
      if (refreshing) await refreshing;
      if (dirty && state && generation === current) {
        dirty = false;
        await refresh();
      }
    }, 200);
  };
}

const choices = { window: ['observatory', 'coast'], finish: ['limestone', 'crystal', 'sea', 'titanium'] };
for (const [key, values] of Object.entries(choices)) {
  try {
    const v = localStorage.getItem('agency.' + key);
    if (values.includes(v)) document.documentElement.dataset[key] = v;
  } catch {
    /* preferences remain scoped to this tab */
  }
}
function notice(text) {
  const box = $('#alerts');
  box.textContent = text;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => {
    box.textContent = '';
  }, 5000);
}
function error(message, form) {
  const holder = (form && $('.form-error', form)) || (sheet.open ? $('#sheet-error') : null);
  if (holder) {
    holder.textContent = message;
    holder.scrollIntoView({ block: 'nearest' });
  } else notice(message);
}
function formBox(id, contents, key = '', extras = null) {
  return h`<form data-form="${id}" data-id="${key}" class="stack" ${extras}>${contents}</form>`;
}
function open(title, body, wide = false, cleanup = null) {
  if (dialogCleanup) dialogCleanup();
  dialogCleanup = cleanup;
  sheet.classList.toggle('wide', wide);
  mount(
    sheet,
    h`<div class="sheet-head"><h2 id="sheet-title">${title}</h2>${ib('close', 'Close dialog', 'close')}</div>
    <div class="sheet-body">${body}<div id="sheet-error" role="alert" class="form-error"></div></div>`,
  );
  restrict(sheet);
  if (!sheet.open) sheet.showModal();
  const target =
    $('input[name=appearance]:checked', sheet) ||
    $('input:not([type=hidden]):not([type=file]),textarea,select', sheet) ||
    $('button', sheet);
  target?.focus({ preventScroll: true });
  sheet.scrollTop = 0;
}
function close() {
  if (sheet.open) sheet.close();
}
sheet.addEventListener('close', () => {
  if (sheet.open || sheet.dataset.movingDirector) return;
  dialogCleanup?.();
  dialogCleanup = null;
  reviewing = [];
  sheet.replaceChildren();
});
function confirmAction(title, text, label, destructive = false) {
  if (ask.open) return Promise.resolve(false);
  mount(
    ask,
    h`<form method="dialog" class="stack">
    <h2 id="ask-title">${title}</h2><p>${text}</p>
    <div class="actions end"><button value="cancel" class="btn outline" autofocus>Cancel</button>
      <button value="yes" class="btn ${destructive ? 'danger' : 'solid'}">${label}</button></div></form>`,
  );
  ask.returnValue = '';
  ask.showModal();
  return new Promise((resolve) =>
    ask.addEventListener('close', () => resolve(ask.returnValue === 'yes'), { once: true }),
  );
}
function download(filename, blob) {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = filename.replace(/[\\/]/g, '-');
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 30000);
}
function jsonFile(filename, data) {
  download(filename, new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' }));
}
function resetSession(reason) {
  ++generation;
  disconnectFeed();
  clearTimeout(pollTimer);
  stopReplay();
  disconnectMap?.();
  voiceCleanup?.();
  voiceCleanup = null;
  close();
  if (ask.open) ask.close();
  state = null;
  etag = '';
  connected = false;
  frozen.clear();
  uncertain.clear();
  inFlight.clear();
  reviewing = [];
  Object.assign(draft, { files: [], brief: '', preset: 'director', model: 'local', budget: 0 });
  mount(app, office.loginForm(reason));
  document.title = 'Connect · Agency';
  $('[name=token]')?.focus();
}
async function request(path, init = {}) {
  const res = await fetch('/api/' + path, {
    credentials: 'same-origin',
    cache: 'no-store',
    redirect: 'error',
    ...init,
  });
  if (res.status === 401 && path !== 'session') {
    resetSession('Connect to your office to continue.');
    throw new Error('Your session has ended.');
  }
  if (!res.ok && res.status !== 304) {
    const err = await res.json().catch(() => null);
    const error = new Error(err?.error || 'The office returned ' + res.status + '.');
    error.status = res.status;
    throw error;
  }
  return res;
}
async function post(path, data, signal, receipt) {
  const headers = { 'Content-Type': 'application/json' };
  if (path === 'action') headers['Idempotency-Key'] = receipt || settings.newId();
  const r = await request(path, { method: 'POST', headers, body: JSON.stringify(data), signal });
  return r.status === 204 ? {} : r.json().catch(() => ({}));
}
async function connect(token) {
  if (!token?.trim()) throw new Error('Enter a token to connect.');
  await post('session', { token: token.trim() });
  generation++;
  etag = '';
  await refresh(true);
}
async function refresh(force = false) {
  if (refreshing) {
    await refreshing;
    if (!force) return;
  }
  clearTimeout(pollTimer);
  const seq = generation;
  const task = (async () => {
    try {
      const headers = etag && !force ? { 'If-None-Match': etag } : {};
      const response = await request('state', { headers, signal: AbortSignal.timeout(12000) });
      if (seq !== generation) return;
      setOnline(true);
      delay = 1500;
      if (response.status === 304) return;
      const next = await response.json();
      if (seq !== generation) return;
      if (!Array.isArray(next.presets) || !Array.isArray(next.jobs))
        throw new Error('Office returned an unsupported state.');
      for (const key of ['rooms', 'events', 'decisions', 'agents', 'profiles', 'devices', 'schedules'])
        next[key] ??= [];
      for (const j of next.jobs) j.artifacts ??= [];
      for (const r of next.rooms) r.members ??= [];
      for (const p of next.presets) {
        p.roles ??= [];
        p.edges ??= [];
      }
      const nextTag = response.headers.get('ETag') || '';
      const previous = state;
      next.me = previous?.me || (await (await request('me')).json());
      if (previous && previous.rev > next.rev) return;
      for (const j of next.jobs)
        if (previous && byID(previous.jobs, j.id)?.revision !== j.revision) frozen.delete(j.id);
      if (!previous || previous.rev !== next.rev || force)
        Object.assign(next, await continuity.continuityData(request, next.me, previous));
      else
        Object.assign(next, {
          node: previous.node,
          edits: previous.edits,
          syncError: previous.syncError,
        });
      next.frozen = frozen;
      if (seq !== generation) return;
      etag = nextTag;
      state = next;
      feedback.observe(previous, next);
      connectFeed();
      if (!previous) {
        draft.model = preferredModel(next);
        if (launchTeam && byID(next.presets, launchTeam)) draft.preset = launchTeam;
        else if (launchTeam)
          notice('This office does not have that team. Import the team template or choose another.');
        launchTeam = '';
        initShell();
        navigate(true);
        offerSetup(next, seq);
      } else if (previous.rev !== next.rev || force) {
        if (
          previous.defaultModel !== next.defaultModel &&
          draft.model === preferredModel(previous) &&
          !draft.brief &&
          !draft.files.length
        )
          draft.model = preferredModel(next);
        drawRail();
        if (route.page !== 'settings' || !['voice', 'hosting', 'contacts'].includes(route.id))
          render({ preserve: true });
        const newest = next.events.at(-1);
        if (
          newest &&
          newest.seq !== previous.events.at(-1)?.seq &&
          (!route.id || route.id === newest.job || route.id === newest.room)
        ) {
          txt('#updates', human(newest.kind) + '. ' + short(newest.text, 110));
        }
      }
    } catch (e) {
      if (seq !== generation) return;
      setOnline(false);
      etag = '';
      if (!state)
        mount(
          app,
          h`<main class="boot">${office.brand()}<h1>Office unavailable</h1><p>${e.message}</p>${btn('sync', 'Reconnect', 'refresh')}</main>`,
        );
      delay = Math.min(30000, delay * 2);
      console.warn('Office refresh:', e.message);
    } finally {
      if (seq === generation) {
        const live = state?.jobs.some((j) => j.status === 'running' || j.status === 'queued');
        pollTimer = setTimeout(
          () => refresh(),
          Math.max(delay, document.hidden ? 30000 : pipe?.readyState === 1 ? 12000 : live ? 1500 : 5000),
        );
      }
    }
  })();
  refreshing = task;
  try {
    await task;
  } finally {
    if (refreshing === task) refreshing = null;
  }
}
function setOnline(yes) {
  connected = yes;
  if (!yes) feedback.disconnected();
  document.body.classList.toggle('offline', !yes);
  const el = $('#sync');
  if (el) mount(el, h`<span></span>${yes ? 'Connected' : 'Reconnect'}`);
}
async function action(type, data = {}) {
  if (!connected) throw new Error('Reconnect before sending this request. Nothing was submitted.');
  const payload = { ...data, action: type };
  const digest = globalThis.crypto?.subtle
    ? await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify(payload)))
    : null;
  const fingerprint = digest ? [...new Uint8Array(digest)].join('-') : type;
  if (inFlight.has(fingerprint)) throw new Error('This request is still in progress.');
  inFlight.add(fingerprint);
  const receipt = uncertain.get(fingerprint) || settings.newId();
  const initial = generation;
  try {
    const record = await post('action', payload, undefined, receipt);
    if (initial !== generation) throw new Error('Session changed. Check the ledger before sending again.');
    uncertain.delete(fingerprint);
    if (type === 'run' || type === 'message') feedback.play('send');
    await refresh(true);
    return record;
  } catch (e) {
    if (e instanceof TypeError && initial === generation) {
      if (digest) uncertain.set(fingerprint, receipt);
      throw new Error('The reply was interrupted. Check the ledger before submitting again.');
    }
    throw e;
  } finally {
    inFlight.delete(fingerprint);
  }
}
async function hosted(modelID, label) {
  const profile = byID(state.profiles, modelID);
  if (!profile || profile.local) return true;
  if (state.localOnly) throw new Error('Hosted models are disabled for this office.');
  return confirmAction(
    'Use ' + profile.name + '?',
    label +
      ' on ' +
      (profile.baseURL || profile.provider) +
      '. Data may leave this host and usage charges may apply.',
    'Continue',
  );
}
function initShell() {
  mount(
    app,
    h`<div class="shell"><button id="veil" aria-label="Close menu" data-action="menuClose" tabindex="-1"></button>
    <aside id="rail"></aside><div class="workspace"><header id="topbar"></header>
    <main id="main" tabindex="-1"></main></div></div>`,
  );
}
function drawRail() {
  if (!state) return;
  document.querySelector('.shell').dataset.page = route.page;
  mount($('#rail'), office.rail(state, route));
  mount($('#topbar'), office.topbar(state, route));
  setOnline(connected);
  menu(document.body.classList.contains('menu-open'), false);
}
function menu(on, focus = true) {
  const rail = $('#rail');
  if (!rail) return;
  document.body.classList.toggle('menu-open', on);
  const toggle = $('[data-action=menu]');
  toggle?.setAttribute('aria-expanded', String(on));
  $('.workspace').inert = on;
  rail.inert = !on;
  if (focus) {
    if (on) $('[data-action=menuClose]', rail)?.focus();
    else toggle?.focus({ preventScroll: true });
  }
}
// A paired room member can message or direct their own local runs, but cannot
// administer the office. Authorization on the host remains authoritative.
function suspended(j) {
  return Boolean(j.transferTo || state.edits?.[j.id] || (j.home && state.node && j.home !== state.node));
}
function restrict(root) {
  if (!state) return;
  const ownerBlocked = ['switch', 'reassign', 'pause', 'resume', 'retry', 'challenge', 'cancel'];
  for (const b of $$('[data-action]', root)) {
    const j = byID(state.jobs, b.dataset.id);
    if (
      j &&
      ((suspended(j) && ownerBlocked.includes(b.dataset.action)) ||
        ((j.transferTo || state.edits?.[j.id]) && ['revise', 'branch'].includes(b.dataset.action)))
    )
      b.hidden = true;
  }
  if (state.me?.owner) return;
  const ownerActions = new Set([
    'agentEdit',
    'createRoom',
    'pair',
    'inviteDevice',
    'makeDefault',
    'revoke',
    'toggleSchedule',
    'wake',
    'schedule',
    'scheduleJob',
    'repeat',
    'invite',
    'leave',
    'createTeam',
    'clone',
    'export',
    'editPreset',
    'saveTeam',
    'import',
    'profile',
    'testProfile',
    'discover',
    'localPolicy',
    'challenge',
  ]);
  const runControls = new Set(['switch', 'revise', 'cancel', 'pause', 'resume', 'retry', 'branch']);
  for (const b of $$('[data-action]', root)) {
    const action = b.dataset.action,
      id = b.dataset.id;
    if (ownerActions.has(action) || (runControls.has(action) && byID(state.jobs, id)?.owner !== state.me.id))
      b.hidden = true;
  }
  for (const b of $$('form[data-form=decide],form[data-form=agent] button[type=submit]', root))
    b.hidden = true;
  for (const b of $$(
    'form[data-form=agent] input,form[data-form=agent] textarea,form[data-form=agent] select',
    root,
  ))
    b.disabled = true;
}
function getRoute() {
  const hash = location.hash.slice(1),
    params = new URLSearchParams(hash);
  const page = [...params.keys()][0] || 'home';
  let view = params.get('view');
  if (page === 'job' && (!view || view === 'together')) {
    view = matchMedia('(min-width: 1100px)').matches ? 'together' : 'team';
  }
  return {
    page,
    id: params.get(page) || '',
    view: view || 'team',
    explicitView: params.has('view'),
    event: params.get('event'),
    receipt: params.get('receipt'),
    section: params.get('section'),
  };
}
function go(url) {
  close();
  menu(false, false);
  if (location.hash === url) navigate();
  else location.hash = url;
}
function navigate(first = false) {
  if (!state) return;
  if (location.hash === '#main') {
    $('#main')?.focus();
    return;
  }
  stopReplay();
  close();
  menu(false, false);
  voiceCleanup?.();
  voiceCleanup = null;
  const old = route;
  route = getRoute();
  if (route.page !== 'job' || old.id !== route.id)
    Object.assign(play, { cursor: null, compare: '', x: 0, y: 0, zoom: 1 });
  if (route.event) {
    const idx = trace().findIndex((e) => e.id === route.event);
    if (idx >= 0) play.cursor = idx;
  }
  if (route.page === 'job') readTeam(byID(state.jobs, route.id));
  drawRail();
  render();
  if (!first) {
    window.scrollTo(0, 0);
    $('#main').focus({ preventScroll: true });
  }
}
function render({ preserve = false } = {}) {
  if (!state) return;
  const root = $('#main');
  const { page, id, view } = route;
  if (!root) return;
  if (!byID(state.presets, draft.preset)) draft.preset = state.presets[0]?.id || '';
  const p = byID(state.profiles, draft.model);
  if (!p || ((state.localOnly || !state.me.owner) && !p.local)) draft.model = preferredModel(state);
  // Keep editable text, focus and selection stable when other clients append events.
  const here = document.activeElement;
  const lock = preserve && root.contains(here);
  const focused = lock
    ? {
        id: here.id,
        name: here.name,
        action: here.dataset.action,
        key: here.dataset.id,
        start: here.selectionStart,
        end: here.selectionEnd,
        href: here.getAttribute('href'),
      }
    : null;
  const scroll = preserve
    ? ['messages', 'ledger'].map((k) => {
        const e = $('#' + k);
        return [k, e?.scrollTop, e ? e.scrollHeight - e.scrollTop - e.clientHeight : 0];
      })
    : [];
  const drafts = preserve
    ? $$('textarea,input:not([type=range]),select[name=target],select[name=jobFilter]', root).map((e) => [
        e.name,
        e.value,
      ])
    : [];
  disconnectMap?.();
  disconnectMap = null;
  let content;
  switch (page) {
    case 'home':
      content = office.home(state, draft);
      break;
    case 'jobs':
      content = office.jobsScreen(state);
      break;
    case 'teams':
      content = office.teams(state, id || draft.preset);
      break;
    case 'decisions':
      content = office.decisionsScreen(state);
      break;
    case 'rooms':
      content = office.rooms(state);
      break;
    case 'schedules':
      content = office.schedules(state);
      break;
    case 'settings':
      content = settings.settings(state, id || 'models');
      break;
    case 'room': {
      const room = byID(state.rooms, id);
      if (room) content = office.roomView(state, room);
      break;
    }
    case 'job': {
      const job = byID(state.jobs, id);
      if (job) {
        const answer = office.personalResult(job, runTeam(job)) &&
          (view === 'output' || (!route.explicitView && !route.event && play.cursor == null && !play.compare));
        content = office.jobView(state, job, view, play, answer);
      }
      break;
    }
  }
  root.className =
    'page-' +
    (['job', 'home', 'room', 'jobs', 'settings', 'teams', 'decisions', 'rooms', 'schedules'].includes(page)
      ? page
      : 'other');
  mount(
    root,
    content ||
      empty(
        'lock',
        'Work unavailable',
        'Check the link or ask the owner for access.',
        h`<a href="#home" class="btn solid">Back to office</a>`,
      ),
  );
  document.title = short($('h1', root)?.textContent || 'Office', 60) + ' · Agency';
  if (page === 'teams') {
    patterns($('#patterns'), state, request);
    const shelf = $('.roster-items'),
      chosen = $('.roster-items [aria-current]');
    if (shelf && chosen && shelf.scrollWidth > shelf.clientWidth) {
      shelf.scrollLeft += chosen.getBoundingClientRect().left - shelf.getBoundingClientRect().left - 10;
    }
  }
  if (page === 'settings' && id === 'hosting') hosting($('#setting-content'), setupBridge());
  if (page === 'settings' && id === 'contacts') {
    if (state.me.owner) voiceCleanup = contacts($('#setting-content'), voiceBridge(), route);
    else
      mount(
        $('#setting-content'),
        empty(
          'lock',
          'Owner access required',
          'Only the office owner can manage contact addresses and permissions.',
        ),
      );
  }
  if (page === 'settings' && id === 'voice')
    voiceCleanup = voiceSettings($('#setting-content'), state, voiceBridge());
  for (const [name, value] of drafts) {
    const field = $('[name="' + CSS.escape(name) + '"]', root);
    if (field) field.value = value;
  }
  if (page === 'jobs') filterJobs();
  updateRecipient();
  for (const [k, y, bottom] of scroll)
    if ($('#' + k) && y != null)
      $('#' + k).scrollTop = k === 'messages' && bottom < 40 ? $('#' + k).scrollHeight : y;
  if (!preserve && $('#messages')) $('#messages').scrollTop = $('#messages').scrollHeight;
  if ($('#runpanel')) {
    bindMap(!preserve);
    refreshPosition();
  }
  restrict(root);
  if (focused) {
    const n = $$('button,textarea,select,input,a', root).find((e) =>
      focused.id
        ? e.id === focused.id
        : focused.name
          ? e.name === focused.name
          : focused.action
            ? e.dataset.action === focused.action && e.dataset.id === focused.key
            : focused.href && e.getAttribute('href') === focused.href,
    );
    if (n) {
      n.focus({ preventScroll: true });
      if (focused.start != null) n.setSelectionRange?.(focused.start, focused.end);
    }
  }
}
const trace = () => state.events.filter((e) => e.job === route.id);
function bindMap(reveal) {
  disconnectMap?.();
  disconnectMap = mapInteractions($('#runpanel'), play, (idx) => seek(idx));
  if (reveal) {
    const el = $('#ledger [aria-current]'),
      box = $('#ledger');
    if (el && box) box.scrollTop += el.getBoundingClientRect().top - box.getBoundingClientRect().top - 8;
  }
}
function seek(index, fromTimer = false) {
  if (!fromTimer) stopReplay();
  const run = byID(state.jobs, route.id),
    events = trace();
  if (!run || !events.length || !$('.diagram')) return;
  const chosen = index == null ? null : clamp(index, 0, events.length - 1);
  if (!fromTimer && chosen !== null && chosen !== (play.cursor ?? events.length - 1)) feedback.play('step');
  play.cursor = chosen;
  const temp = document.createElement('div');
  mount(temp, tracePanel(state, run, route.view, play, true));
  // Never replace the slider during a pointer or keyboard drag.
  for (const sel of ['#visual', '.event-focus']) {
    if ($(sel) && $(sel, temp)) $(sel).replaceWith($(sel, temp));
  }
  const idx = traceKey(events, play.cursor);
  const slider = $('[name=scrub]');
  slider.value = String(idx);
  slider.setAttribute('aria-valuetext', $('[name=scrub]', temp).getAttribute('aria-valuetext'));
  txt('.scrubber .number', idx + 1 + ' / ' + events.length);
  $('.scrubber [data-action=next]').disabled = idx >= events.length - 1;
  $('.scrubber [data-action=previous]').disabled = idx <= 0;
  $('.scrubber [data-action=follow]').className = 'btn ' + (play.cursor == null ? 'current-event' : 'soft');
  $$('#ledger button').forEach((el) =>
    el.dataset.id === events[idx].id
      ? el.setAttribute('aria-current', 'true')
      : el.removeAttribute('aria-current'),
  );
  refreshPosition();
  bindMap(true);
}

function refreshPosition() {
  const details = $('#reviewing');
  if (!details) return;
  const events = trace();
  const position = traceKey(events, play.cursor);
  const here = events[position];
  details.hidden = !here || play.cursor === null;
  if (!details.hidden)
    details.textContent =
      'Viewing event ' + (position + 1) + ' of ' + events.length + ' · ' + here.progress + '%';
  document.querySelector('.job')?.classList.toggle('reviewing', !details.hidden);
}
function stopReplay() {
  clearInterval(replayTimer);
  play.playing = false;
  const b = $('.playbutton');
  if (b) {
    b.dataset.action = 'play';
    b.title = 'Replay';
    b.setAttribute('aria-label', 'Replay');
    mount(b, icon('play'));
  }
}
function startReplay() {
  stopReplay();
  play.playing = true;
  const b = $('.playbutton');
  b.dataset.action = 'stopReplay';
  b.title = 'Pause replay';
  b.setAttribute('aria-label', 'Pause replay');
  mount(b, icon('pause'));
  if (play.cursor == null || play.cursor >= trace().length - 1) seek(0, true);
  replayTimer = setInterval(() => {
    if (play.cursor == null || play.cursor >= trace().length - 1) {
      stopReplay();
      seek(null);
      return;
    }
    seek(play.cursor + 1, true);
  }, 1050);
}
function updateRecipient() {
  const to = $('.compose-message [name=target]');
  if (to) txt('#send-label', to.value ? 'Delegate' : 'Send');
}
function filterJobs() {
  const q = $('[name=jobSearch]')?.value.trim().toLowerCase() || '',
    filter = $('[name=jobFilter]')?.value;
  if (!state.jobs.length) return;
  const items = sorted(state.jobs).filter(
    (j) =>
      (!filter || j.status === filter) &&
      (!q || [j.title, j.brief, j.preset].join(' ').toLowerCase().includes(q)),
  );
  mount(
    $('#worklist'),
    items.length
      ? office.jobRows(state, items)
      : empty('search', 'No matching work', 'Try a different search or status.'),
  );
}
function choose(id, brief = draft.brief) {
  if (draft.preset !== id) feedback.play('select');
  if (draft.preset !== id || !brief) draft.files = [];
  draft.preset = id;
  draft.brief = brief;
  go('#home');
  setTimeout(() => $('#brief')?.focus(), 15);
}
function search(q) {
  const includes = (v) => v.toLowerCase().includes(q.trim().toLowerCase());
  const items = [
    ...sorted(state.jobs)
      .filter((j) => includes(j.title + ' ' + j.brief))
      .map((j) => [fragment('job', j.id), office.titleOf(j), 'folder']),
    ...state.rooms.filter((r) => includes(r.name)).map((r) => [fragment('room', r.id), r.name, 'room']),
    ...state.presets.filter((p) => includes(p.name)).map((p) => [p.id, p.name, 'team']),
  ].slice(0, 35);
  mount(
    $('#results'),
    items.length
      ? items.map(([link, label, ic]) =>
          ic === 'team'
            ? btn('choose', label, ic, link, 'search-item')
            : h`<a href="${link}" class="btn search-item">${icon(ic, 17)} ${label}</a>`,
        )
      : empty('search', 'Nothing found', 'Try another name.'),
  );
}
function selectModel(id) {
  if (!state || !byID(eligible(state), id)?.ready) return;
  draft.model = id;
  if (route.page === 'home') render({ preserve: true });
}
function setupBridge() {
  return {
    ...voiceBridge(),
    selectModel,
    selectedModel: () => draft.model,
    invite: () => inviteDevice(voiceBridge()),
    home: () => go('#home'),
    talk: () => conversation(voiceBridge(), 'desk').catch((e) => error(e.message)),
  };
}
let setupRequested = false;
function offerSetup(initial, seq) {
  const requested = setupRequested;
  setupRequested = false;
  if (!requested && !needsSetup(initial)) return;
  if (!initial.me.owner && eligible(initial).some((p) => p.ready)) return;
  // The authenticated snapshot already carries the chosen default. Waiting for
  // a separate sign-in probe first can leave an empty office onscreen for seconds.
  if (!requested && byID(eligible(initial), initial.defaultModel)?.ready) return;
  if (generation !== seq || !state || sheet.open || ask.open || (draft.brief && !launchTeam && eligible(initial).some((item) => item.ready))) return;
  startSetup(setupBridge());
}

function voiceBridge() {
  return {
    request,
    post,
    open,
    close,
    notice,
    confirmAction,
    action,
    refresh,
    root: sheet,
    feedback,
    useBrief: (text) => {
      choose(draft.preset, text);
    },
    review: (id, text) =>
      open(
        'Revise assignment',
        formBox('revise', h`${area('brief', 'Revised brief', text, '', 7)}${submit('Apply revision')}`, id),
      ),
    assign: (room, text) =>
      open(
        'Assign work',
        formBox(
          'run',
          settings.jobForm(state, byID(state.rooms, room)?.preset || draft.preset, draft.model, text, room),
        ),
      ),
    current: () => state,
  };
}

async function openArtifact(id) {
  const file = state.jobs.flatMap((j) => j.artifacts).find((f) => f.id === id);
  if (!file) throw new Error('The file is not available to this device.');
  const url = '/api/artifacts/' + encodeURIComponent(id);
  const isText =
    file.type.startsWith('text/') ||
    /\.(md|json|txt|ts|js|log|csv|go|html|py|yaml|css|svg)$/i.test(file.name);
  const canRead = isText && file.size < 500000;
  let contents = '',
    integrity = 'Recorded SHA-256';
  if (canRead) {
    const data = await (await request('artifacts/' + encodeURIComponent(id))).arrayBuffer();
    if (globalThis.crypto?.subtle && file.sha256) {
      const digest = await crypto.subtle.digest('SHA-256', data);
      const hex = [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
      if (hex !== file.sha256.toLowerCase())
        throw new Error('The file differs from the recorded digest. Preview stopped.');
      integrity = 'Verified SHA-256';
    }
    contents = new TextDecoder().decode(data);
  }
  open(
    file.name,
    h`<div class="stack"><div class="between"><small>${file.type}</small><a class="btn solid" href="${url}" download="${file.name}">${icon('download', 16)} Download</a></div>
    ${canRead ? h`<pre class="document" tabindex="0">${contents}</pre>` : h`<p>Download this file to view it on your device.</p>`}
    <small>${integrity}</small><code>${file.sha256}</code></div>`,
    true,
  );
}
async function portable(id, version) {
  return (
    await request(
      'teams/' + encodeURIComponent(id) + (version ? '?version=' + encodeURIComponent(version) : ''),
    )
  ).json();
}
function showPreset(p) {
  if (!p) throw new Error('This team is no longer available.');
  open(
    p.name,
    h`${office.presetDetail(p)}
    ${p.version > 1 && formBox('version', h`${field('version', 'Earlier version', p.version - 1, { type: 'number', min: 1, max: p.version - 1 })}${submit('Review portable version', 'branch', 'soft')}`, p.id)}`,
    true,
  );
}
async function reviewDownload(p) {
  open(
    'Check shared template',
    h`<div class="stack"><p>Review the names and responsibilities. Work history, device access, model credentials and previous permissions stay in the office.</p>
    <pre class="document">${JSON.stringify(p, null, 2)}</pre><div class="actions">
      ${btn('confirmExport', 'Download team', 'download', '', 'solid')}${btn('copyVersion', 'Use as a copy', 'copy')}</div></div>`,
  );
  $('[data-action=confirmExport]').onclick = () => {
    jsonFile(p.id + '.json', p);
    close();
  };
  $('[data-action=copyVersion]').onclick = () => open('Duplicate team', settings.presetForm(p, true), true);
}
function revealDecision(d) {
  if (!d) throw new Error('This decision was withdrawn.');
  open(d.title, office.decisionDetail(state, d));
}
function switchForm(j) {
  if (['cancelled', 'done'].includes(j.status)) return openBranch(j);
  open(
    'Switch model',
    formBox(
      'switch',
      h`<p>Keep this run, its evidence and the room’s access. Unfinished work will use the new profile.</p>
   ${select('model', 'Model profile', profileOptions(state), j.model)}${submit('Switch model', 'swap')}`,
      j.id,
      h`data-version="${j.revision}"`,
    ),
  );
}
function openBranch(j, cause = '') {
  const e = byID(state.events, cause);
  open(
    'Branch work',
    formBox(
      'branch',
      h`<p>${e ? 'Keep files through ' + stamp(e.at) + '.' : 'Keep a copy of this run’s files.'} The new assignment stays in this room.</p>
    ${area('brief', 'New brief', j.brief, '', 4)}
    ${settings.jobForm(state, j.preset, j.model, '', '', true)}`,
      j.id,
      h`data-cause="${cause}" data-version="${j.revision}"`,
    ),
  );
}
function roomHandoff(room, text = '', job = '') {
  const choices = state.rooms.filter((r) => r.id !== room);
  const body = choices.length
    ? formBox(
        'handoff',
        h`<p>Only the text below will enter the other room. Review it before sending. Files, history and permissions stay here.</p>
    ${select('target', 'Destination', choices)}${area('text', 'Exact text to share', text, 'Write a short handoff', 6)}${submit('Share this text', 'arrow')}`,
        room,
        h`data-job="${job}"`,
      )
    : h`<p>Create another room first.</p>${btn('createRoom', 'New room', 'plus')}`;
  open('Hand off context', body);
}
function resetCatalog(form) {
  form.catalog = [];
  $('#profile-models', form).replaceChildren();
  mount(form.elements.effort, options(effortChoices(), 'auto'));
  txt('#profile-catalog-status', '', form);
}
function profileEfforts(form) {
  const model = byID(form.catalog, form.elements.model.value.trim());
  const provider = form.elements.provider.value;
  mount(form.elements.effort, options(effortChoices(model, provider), form.elements.effort.value));
  if (model) {
    const context = modelContext(model, onHost(provider, form.elements.baseURL.value.trim()));
    if (context > 0) form.elements.context.value = context;
  }
}
async function loadProfileCatalog(form) {
  if (!form || !state?.me.owner) return;
  const fields = form.elements,
    provider = fields.provider.value;
  const baseURL = provider === 'codex' ? '' : fields.baseURL.value.trim();
  if (baseURL) {
    let target;
    try {
      target = new URL(baseURL);
    } catch {
      throw new Error('Enter a valid provider URL.');
    }
    if (
      target.username ||
      target.password ||
      target.search ||
      target.hash ||
      !(target.protocol === 'https:' || (target.protocol === 'http:' && onHost(provider, baseURL)))
    )
      throw new Error('Use a trusted HTTPS or local endpoint without credentials or query parameters.');
  }
  if (!onHost(provider, baseURL)) {
    if (state.localOnly) throw new Error('Allow hosted services in Settings before checking this provider.');
    if (
      !(await confirmAction(
        'Check available models?',
        'Look up models on ' + (baseURL || provider) + '. Your work stays in the office.',
        'Check models',
      ))
    )
      return;
  }
  if (!form.isConnected) return;
  const key = provider === 'codex' ? '' : fields.key.value.trim();
  const saved = byID(state.profiles, form.dataset.id);
  const matched = saved && provider === saved.provider && baseURL === saved.baseURL;
  const input = {
    provider,
    baseURL,
    key,
    profileID: matched ? saved.id : '',
    model: fields.model.value.trim(),
  };
  txt('#profile-catalog-status', 'Checking…', form);
  let result;
  try {
    result = await post('setup/catalog', input);
  } finally {
    txt('#profile-catalog-status', '', form);
  }
  if (
    !form.isConnected ||
    fields.provider.value !== provider ||
    (provider !== 'codex' && (fields.key.value.trim() !== key || fields.baseURL.value.trim() !== baseURL))
  )
    return;
  form.catalog = result.models || [];
  mount($('#profile-models', form), options(form.catalog.map((m) => [m.id, m.name || m.id])));
  if (!fields.model.value && form.catalog.length) fields.model.value = form.catalog[0].id;
  profileEfforts(form);
  txt(
    '#profile-catalog-status',
    form.catalog.length + ' models. Select a model ID to update reasoning.',
    form,
  );
  $('details', form).open = true;
  fields.model.focus();
}
function setupProvider(form, changed = false) {
  const codex = form.elements.provider.value === 'codex';
  $('#credentials').hidden = codex;
  $('#codex-access').hidden = !codex;
  if (changed) {
    resetCatalog(form);
    form.elements.baseURL.value = '';
    form.elements.key.value = '';
    form.elements.model.value = '';
  }
}
async function click(button) {
  const { action: type, id, preset, cause } = button.dataset;
  const s = state,
    job = s && byID(s.jobs, id),
    current = s && byID(s.jobs, route.id);
  switch (type) {
    case 'close':
      close();
      break;
    case 'menu':
      menu(true);
      break;
    case 'menuClose':
      menu(false);
      break;
    case 'sync':
      await refresh(true);
      if (connected) notice('Office is up to date.');
      break;
    case 'new':
      choose('director', '');
      break;
    case 'appearance':
      menu(false, false);
      open('Appearance', office.appearance(feedback.options), false, () =>
        sheet.classList.remove('design-picker'),
      );
      sheet.classList.add('design-picker');
      break;
    case 'previewSound':
      feedback.play($('.feedback-options select', sheet)?.value ?? 'complete', true);
      break;
    case 'theme':
      feedback.play('switch');
      break;
    case 'sample': {
      const key = button.dataset.sample;
      if (!Object.hasOwn(choices, key) || !choices[key].includes(id)) return;
      if (document.documentElement.dataset[key] !== id) feedback.play('switch');
      document.documentElement.dataset[key] = id;
      try {
        localStorage.setItem('agency.' + key, id);
      } catch {
        /* apply locally */
      }
      for (const choice of $$('[data-sample]', sheet)) {
        if (choice.dataset.sample === key)
          choice.setAttribute('aria-pressed', String(choice.dataset.id === id));
      }
      break;
    }
    case 'help':
      menu(false, false);
      open(
        'Agency shortcuts',
        h`<div class="stack"><dl class="facts"><dt><kbd>⌘ / Ctrl K</kbd></dt><dd>New brief</dd><dt><kbd>/</kbd></dt><dd>Find work, rooms and teams</dd><dt><kbd>⌘ / Ctrl ↵</kbd></dt><dd>Send a brief or room message</dd><dt><kbd>Esc</kbd></dt><dd>Close a sheet or menu</dd><dt><kbd>← →</kbd></dt><dd>Scrub the focused timeline</dd><dt><kbd>+ / −</kbd></dt><dd>Zoom the focused map</dd></dl>
      <p>Select a name to inspect a role. Follow the ledger for a complete text record, including failed steps. Choosing Latest returns to the current event.</p><p>Connected to ${s.host}. This browser follows the reduced motion and contrast preferences of your device.</p>${btn('signout', 'Disconnect', 'logout')}</div>`,
      );
      break;
    case 'search':
      open(
        'Find in your office',
        h`${field('officeSearch', 'Search', '', { type: 'search' })}<div id="results"></div>`,
      );
      search('');
      break;
    case 'localMedia':
      if (!s.me.owner || draft.model !== 'starter') return;
      if (s.defaultModel !== draft.model) {
        const selected = byID(s.profiles, draft.model);
        if (!selected?.local || !selected.ready ||
            !(await confirmAction('Use ' + selected.name + ' for new briefs?',
              'To read files privately, this downloaded model must be the office default. Your draft stays here.',
              'Use for new briefs'))) return;
        if (draft.model !== 'starter' || !state?.me.owner) return;
        await action('defaultModel', { model: draft.model });
      }
      addLocalMedia(setupBridge(), (text) => {
        const brief = $('#brief');
        if (!brief) throw new Error('Open your brief before adding text.');
        const next = brief.value ? brief.value + '\n\n' + text : text;
        if (next.length > brief.maxLength) throw new Error('Shorten the new text to fit your brief.');
        brief.value = next;
        draft.brief = next;
        close();
        brief.focus();
        brief.setSelectionRange(next.length, next.length);
      });
      break;
    case 'attach':
      reviewing = draft.files.map((f) => ({ ...f }));
      open('Attach source files', files.attachmentSheet(reviewing), true);
      break;
    case 'removeSource':
      reviewing = files.readPaths($('[data-form=attachments]'), reviewing).filter((_, i) => i !== Number(id));
      open('Attach source files', files.attachmentSheet(reviewing), true);
      break;
    case 'pick':
      open('Choose a team', office.teamRows(s, s.presets, true), true);
      break;
    case 'choose':
      choose(id);
      break;
    case 'rosterRole': {
      const team = byID(s.presets, preset);
      const role = byID(team?.roles, id);
      if (!role) throw new Error('This team has changed. Select the role again.');
      open(role.name, office.rosterRole(team, role));
      break;
    }
    case 'preset':
      showPreset(byID(s.presets, id));
      break;
    case 'example':
      if (byID(s.presets, 'checkout'))
        choose(
          'checkout',
          'Verify one-tap checkout when two discounts apply. Recover from a failed test and prove the fix.',
        );
      else
        choose(
          'research',
          'Compare two ways to start a business with a small team. Identify the assumptions and propose a first test.',
        );
      break;
    case 'decision':
      revealDecision(byID(s.decisions, id));
      break;
    case 'pause':
    case 'resume':
    case 'retry':
    case 'cancel':
      if (
        type === 'cancel' &&
        !(await confirmAction(
          'Cancel this run?',
          'The ledger and existing files will remain available.',
          'Cancel run',
          true,
        ))
      )
        return;
      if (['resume', 'retry'].includes(type) && !(await hosted(job.model, 'Continue this brief'))) return;
      await action(type, { job: id, version: job.revision });
      close();
      notice('Run updated.');
      break;
    case 'revise':
      if (['done', 'cancelled'].includes(job.status)) {
        openBranch(job);
        break;
      }
      open(
        'Revise assignment',
        formBox(
          'revise',
          h`<p>Save a new brief and restart the plan. The earlier revision remains in the ledger.</p>${area('brief', 'Revised brief', job.brief, '', 7)}${submit('Apply revision')}`,
          id,
          h`data-version="${job.revision}"`,
        ),
      );
      break;
    case 'challenge':
      open(
        'Challenge the goal',
        formBox(
          'challenge',
          h`<p>The team will wait for the owner’s decision before changing the mandate.</p>
       ${area('text', 'Contrary evidence', '', 'What challenges the goal?')}${area('brief', 'Proposed goal', job.brief)}
       ${submit('Request a decision', 'review')}`,
          id,
          h`data-version="${job.revision}"`,
        ),
      );
      break;
    case 'brief':
      open(
        'Original & revised briefs',
        h`<div class="stack">${(job.goals?.length ? job.goals : [job.brief]).map((g, i) => h`<div><small>Brief ${i + 1}</small><p class="prose">${g}</p></div>`)}
      ${btn('revise', ['cancelled', 'done'].includes(job.status) ? 'Branch run' : 'Revise brief', 'edit', id)}</div>`,
      );
      break;
    case 'jobTools':
      open('Run actions', office.jobActions(s, job));
      break;
    case 'adoption': {
      const parent = byID(s.jobs, job.parent);
      if (!parent) throw new Error('Parent unavailable');
      const item = (title, run) =>
        h`<div class="stack"><b>${title}</b><p>${run.model} · ${run.preset} · ${run.spent} tokens · ${run.artifacts.length} files</p><p>${short(run.result || run.brief, 1200)}</p></div>`;
      open(
        'Compare results',
        h`<div class="stack">${item('Original', parent)}<hr>${item('This branch', job)}<p>Keep both histories. Choose this result for the original run. No external action is approved.</p><button class="btn solid" type="button" data-action="adopt" data-id="${id}" data-version="${job.revision}" data-parent="${parent.revision}">Use this result</button></div>`,
      );
      break;
    }
    case 'adopt': {
      if (
        !(await confirmAction(
          'Use this branch?',
          'The earlier result stays in the ledger.',
          'Use this result',
        ))
      )
        return;
      await action('adopt', {
        job: id,
        approve: true,
        version: Number(button.dataset.version),
        parentVersion: Number(button.dataset.parent),
      });
      close();
      go(fragment('job', job.parent));
      notice('Result adopted. Both histories preserved.');
      break;
    }
    case 'reassign': {
      await readTeam(job);
      const roster = runTeam(job).roles.flatMap((r) => r.partners);
      const available = s.agents.filter((a) => !roster.some((b) => b.id === a.id));
      const opts = (list) => list.map((a) => [a.id, a.role + ' · ' + a.name]);
      open(
        'Switch agent',
        formBox(
          'reassign',
          h`<p>Keep the existing brief and completed work. The incoming agent receives this assignment only. Access is limited to permissions both agents share.</p>
        ${select('actor', 'Current agent', opts(roster), roster[job.step]?.id)}
        ${select('target', 'Incoming agent', opts(available))}
        ${area('text', 'Reason for the change', '', 'What should the next person know?', 2)}
        ${submit('Hand over', 'swap')}`,
          job.id,
          h`data-version="${job.revision}"`,
        ),
      );
      break;
    }
    case 'switch':
      switchForm(job);
      break;
    case 'branch':
      openBranch(job, cause || '');
      break;
    case 'agent': {
      const a =
        byID(s.agents, id) ||
        byID(s.presets, preset)
          ?.roles.flatMap((r) => r.partners)
          .find((a) => a.id === id);
      if (!a) throw new Error('Identity is no longer assigned.');
      open(a.name, settings.agentForm(s, a));
      break;
    }
    case 'role': {
      const p = runTeam(current),
        r = byID(p.roles, id);
      open(r.name, office.roleDetail(s, current, r, play.cursor == null ? null : trace()[play.cursor]));
      break;
    }
    case 'listRoles':
      showPreset(runTeam(current));
      break;
    case 'saveTeam':
      open(
        'Use this team',
        formBox(
          'saveTeam',
          h`<p>Make a reusable team from this run. Roles and routes transfer. No private brief, files or credentials will carry over.</p>
       ${field('name', 'Name', byID(s.presets, job.preset)?.name + ' copy', { required: true })}${submit('Open with a blank brief', 'arrow')}`,
          id,
        ),
      );
      break;
    case 'clone':
      open('Duplicate team', settings.presetForm(await portable(id), true), true);
      break;
    case 'export':
      await reviewDownload(await portable(id));
      break;
    case 'import':
      open(
        'Import team',
        formBox(
          'import',
          h`<p>Review the JSON before saving it as a new team. Imported identities have fresh permissions.</p><label class="field"><span>JSON file</span><input type="file" accept=".json,application/json" name="file"></label>${area('definition', 'Team JSON', '', 'Paste a team definition here.', 9)}${submit('Review team', 'arrow')}`,
        ),
        true,
      );
      break;
    case 'editPreset':
      open('Edit team', settings.presetForm(byID(s.presets, id)), true);
      break;
    case 'createTeam':
      open(
        'New team',
        formBox(
          'createTeam',
          h`${field('name', 'Team name', '', { required: true })}
      ${area('text', 'How should the team work?', '', 'Describe the work, or enter one role and its duties per line.')}
      <p>Review the generated roles and permissions before assigning work.</p>${submit('Create team', 'team')}`,
        ),
      );
      break;
    case 'createRoom':
      open(
        'New room',
        formBox(
          'room',
          h`${field('name', 'Room name', '', { required: true })}
      ${select(
        'kind',
        'Room type',
        ['private', 'shared', 'project', 'office'].map((k) => [k, human(k)]),
        'private',
      )}
      ${select('preset', 'Default team', s.presets, draft.preset)}${submit('Create room', 'room')}`,
        ),
      );
      break;
    case 'invite': {
      const r = byID(s.rooms, id),
        available = agentOptions(s).filter(([k]) => !r.members.includes(k));
      open(
        'Room membership',
        h`<div class="stack">${available.length > 0 && formBox('invite', h`${select('actor', 'Invite a specialist', available)}${submit('Invite', 'plus')}`, id)}
        <p>To give another person a view of this room, pair their device with access to this room only.</p><a href="#settings=devices" class="link">Pair a device ${icon('upRight', 14)}</a>
        ${r.members.map((m) => {
          const a = byID(s.agents, m);
          return (
            a &&
            h`<div class="between">${a.name} · ${a.role}${btn('leave', 'Remove', 'close', a.id, 'linkish', h`data-room="${id}"`)}</div>`
          );
        })}</div>`,
      );
      break;
    }
    case 'leave':
      await action('leave', { actor: id, room: button.dataset.room });
      close();
      break;
    case 'roomRun':
      open(
        'Assign work',
        formBox('run', settings.jobForm(s, byID(s.rooms, id)?.preset || draft.preset, draft.model, '', id)),
      );
      break;
    case 'delegate': {
      const e = byID(s.events, id);
      open(
        'Turn into an assignment',
        formBox('run', settings.jobForm(s, byID(s.rooms, e.room)?.preset, draft.model, e.text, e.room)),
      );
      break;
    }
    case 'handoff': {
      const e = byID(s.events, id);
      roomHandoff(e.room, e.text, e.job);
      break;
    }
    case 'handoffRoom':
      roomHandoff(id);
      break;
    case 'repeat':
      return openRepeat(job);
    case 'scheduleJob':
      open(
        'Schedule this work',
        settings.scheduleForm(s, {
          name: office.titleOf(job),
          brief: job.brief,
          room: job.room,
          preset: job.preset,
          model: job.model,
          budget: job.budget,
        }),
      );
      break;
    case 'schedule': {
      const saved = byID(s.schedules, id);
      if (saved?.sourceJob) return openRepeat(byID(s.jobs, saved.sourceJob));
      open(id ? 'Edit schedule' : 'New schedule', settings.scheduleForm(s, saved || {}));
      break;
    }
    case 'wake':
    case 'toggleSchedule': {
      const sc = byID(s.schedules, id);
      const starting = type === 'wake' || sc.paused;
      const automatic = type === 'toggleSchedule' && sc.paused && sc.trigger !== 'manual';
      if (starting && sc.sourceJob) {
        const team = await originalTeam(byID(s.jobs, sc.sourceJob));
        if (!(await approveRepeat(voiceBridge(), sc, team, automatic))) return;
      } else if (starting && !(await hosted(sc.model, 'Run scheduled work'))) return;
      const record = await action(type, { id, ...(sc.sourceJob && automatic && { approve: true }) });
      if (type === 'wake') go(fragment('job', record.id));
      break;
    }
    case 'seek':
      seek(trace().findIndex((e) => e.id === id));
      break;
    case 'eventDetail':
      open('Recorded event', traceEvent(s, byID(s.events, id)));
      break;
    case 'play':
      startReplay();
      break;
    case 'stopReplay':
      stopReplay();
      break;
    case 'previous':
    case 'next':
      seek(traceKey(trace(), play.cursor) + (type === 'next' ? 1 : -1));
      break;
    case 'follow':
      seek(null);
      break;
    case 'artifact':
      await openArtifact(id);
      break;
    case 'setup':
      startSetup(setupBridge());
      break;
    case 'inviteDevice':
      if (state.me.owner) inviteDevice(voiceBridge());
      break;
    case 'makeDefault':
      if (!state.me.owner || !byID(eligible(state), id)?.ready) return;
      await action('defaultModel', { model: id });
      selectModel(id);
      notice('New briefs will use this model.');
      break;
    case 'profileCatalog':
      await loadProfileCatalog(button.form);
      break;
    case 'profile':
      open(id ? 'Edit profile' : 'New model profile', settings.profileForm(byID(s.profiles, id)));
      setupProvider($('[data-form=profile]'));
      break;
    case 'localPolicy': {
      if (
        !(await confirmAction(
          s.localOnly ? 'Allow hosted profiles?' : 'Switch to local models only?',
          s.localOnly
            ? 'Configured hosted profiles can receive future assignments. Check assignments before sharing private material.'
            : 'Work that uses hosted models may pause.',
          'Apply policy',
        ))
      )
        return;
      await action('localOnly', { enabled: !s.localOnly });
      break;
    }
    case 'discover':
    case 'testProfile': {
      if (!(await hosted(id, type === 'discover' ? 'Read available models' : 'Test this model'))) return;
      const r = await action(type === 'discover' ? 'discover' : 'test', { model: id });
      if (type === 'testProfile')
        open(
          'Connection test',
          h`<div class="stack"><b>${byID(state.profiles, id)?.name}</b><p class="prose">${r.text || 'Test succeeded.'}</p>${btn('close', 'Done', 'check', '', 'solid')}</div>`,
        );
      else
        open(
          'Available models',
          h`<div class="stack"><p>Choose a model to edit a copy of this profile.</p>${(r.models || []).map((m) => btn('useModel', m, 'model', id, 'soft', h`data-model="${m}"`))}${!r.models?.length && h`<p>No models returned.</p>`}</div>`,
        );
      break;
    }
    case 'useModel': {
      const p = byID(s.profiles, id);
      open(
        'New model profile',
        settings.profileForm({ ...p, id: '', model: button.dataset.model, name: button.dataset.model }),
      );
      setupProvider($('[data-form=profile]'));
      break;
    }
    case 'conflict': {
      const pair = s.edits?.[id];
      open('Competing revisions', continuity.compareRevisions(s, id), true);
      const f = $('[data-form=resolve]', sheet);
      if (f) f.reviewed = JSON.stringify(pair);
      break;
    }
    case 'copyResult': {
      if (!job?.result || job.status !== 'done') return;
      try {
        await navigator.clipboard.writeText(job.result);
        notice('Answer copied.');
      } catch {
        const content = $('#personal-result');
        if (!content) return;
        const range = document.createRange();
        range.selectNodeContents(content);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
        notice('Select Copy to copy the highlighted answer.');
      }
      break;
    }
    case 'copyNode':
      await navigator.clipboard.writeText(s.node);
      button.textContent = 'Node ID copied';
      break;
    case 'syncGuide':
      open('Connect offices', continuity.syncGuide(s, id));
      continuity.prepareSync(s, sheet);
      break;
    case 'transfer':
      open(
        job.transferTo ? 'Cancel pending offer' : 'Transfer execution',
        continuity.transfer(s, job, (await (await request('exchange')).json()).peers?.[job.room]),
      );
      break;
    case 'pair':
      open('Pair a device', settings.pairForm(s));
      break;
    case 'revoke':
      if (
        await confirmAction(
          'Revoke access?',
          'This device loses access and its running work may pause.',
          'Revoke device',
          true,
        )
      ) {
        await action('revoke', { id });
        notice('Access revoked.');
      }
      break;
    case 'copyToken':
      await navigator.clipboard.writeText($('[name=deviceToken]').value);
      button.textContent = 'Token copied';
      break;
    case 'call':
    case 'talk':
      menu(false, false);
      if (sheet.classList.contains('floating-director')) {
        $('#start-mic', sheet)?.click();
        break;
      }
      await conversation(
        voiceBridge(),
        id || current?.room || 'desk',
        current?.id,
        type === 'call' ? button : null,
      );
      break;
    case 'signout':
      if (
        await confirmAction(
          'Disconnect this browser?',
          'You will need a valid private token to reconnect.',
          'Disconnect',
        )
      ) {
        await request('session', { method: 'DELETE' });
        resetSession('');
      }
      break;
  }
}

const frozen = new Map();
function runTeam(job) {
  return frozen.get(job?.id) || byID(state.presets, job?.preset);
}
async function readTeam(job) {
  if (!job || frozen.has(job.id)) return;
  const seq = generation;
  try {
    const p = await (await request('jobs/' + encodeURIComponent(job.id) + '/team')).json();
    if (seq !== generation || !p.roles) return;
    frozen.set(job.id, p);
    if (route.page === 'job' && (route.id === job.id || play.compare === job.id)) render({ preserve: true });
  } catch {
    /* Older servers may only expose the current preset. */
  }
}
async function originalTeam(job) {
  if (!repeatable(state, job) || suspended(job)) throw new Error('Review the completed assignment in its original office.');
  await readTeam(job);
  const team = frozen.get(job.id);
  if (!team) throw new Error('We couldn’t check this team’s access. Reconnect and try again.');
  return team;
}

async function openRepeat(job) {
  const team = await originalTeam(job);
  if (!state || !repeatable(state, byID(state.jobs, job.id))) return;
  const current = state.schedules.find((item) => item.sourceJob === job.id);
  open(current ? 'Manage schedule' : 'Keep doing this', repeatForm(state, job, team, settings));
  prepareRepeat($('[data-form=repeat]', sheet));
}

async function consentForRun(preset, model) {
  const team = byID(state.presets, preset);
  if (!team) throw new Error('Select a team.');
  const profileIDs = [
    ...new Set([model, ...team.roles.flatMap((r) => r.partners.map((a) => a.model))].filter(Boolean)),
  ];
  const hostedProfiles = profileIDs.map((id) => byID(state.profiles, id)).filter((p) => p && !p.local);
  if (hostedProfiles.length && state.localOnly)
    throw new Error('This team includes a hosted model. Review its routing or your local-only setting.');
  if (!hostedProfiles.length) return true;
  return confirmAction(
    'Approve hosted processing?',
    'The brief and relevant context may leave this office via ' +
      hostedProfiles.map((p) => p.name + ' (' + (p.baseURL || p.provider) + ')').join(', ') +
      '. Provider charges or usage limits may apply.',
    'Allow this assignment',
  );
}
async function handleForm(form, submitter) {
  const fd = new FormData(form);
  const v = Object.fromEntries(fd.entries());
  const { form: type, id = '', job = '', version, cause = '' } = form.dataset;
  const localForm = app.contains(form);
  const s = state;
  const text = (name) => String(v[name] || '').trim();
  const n = (name) => Number(v[name] || 0);
  const meta = { job: id, version: Number(version) || 0 };
  let response;
  switch (type) {
    case 'login':
      await connect(v.token);
      return;
    case 'attachments': {
      const checked = files.readPaths(form, reviewing);
      files.validateSources(checked);
      draft.files = checked;
      close();
      render({ preserve: true });
      $('#brief')?.focus();
      return;
    }
    case 'run': {
      const preset = v.preset || draft.preset,
        brief = text('brief'),
        model = v.model || draft.model;
      if (!brief) throw new Error('Enter a brief.');
      if (!(await consentForRun(preset, model))) return;
      const room = text('room') || (!s.me.owner ? s.rooms[0]?.id : '') || '';
      const withFiles = localForm && files.canAttach(preset) && draft.files.length;
      response = await action('run', {
        brief,
        preset,
        model,
        room,
        budget: n('budget') || draft.budget,
        ...(withFiles ? { files: files.asMap(draft.files) } : {}),
      });
      if (localForm) {
        draft.brief = '';
        draft.budget = 0;
        draft.files = [];
        reviewing = [];
      }
      go(fragment('job', response.id));
      return;
    }
    case 'message': {
      const target = text('target'),
        a = byID(s.agents, target);
      if (a && !(await hosted(a.model || 'local', 'Delegate this message'))) return;
      if (
        a &&
        !(await confirmAction(
          'Delegate to ' + a.name + '?',
          'This will start a new assignment and record the message in this room.',
          'Delegate',
        ))
      )
        return;
      response = await action('message', { room: id, text: text('text'), job, target });
      if ($('#roomtext')) $('#roomtext').value = '';
      if ($('#messages')) $('#messages').scrollTop = $('#messages').scrollHeight;
      if (byID(state.jobs, response.id)) go(fragment('job', response.id));
      return;
    }
    case 'room':
      response = await action(type, { name: text('name'), preset: v.preset, kind: v.kind });
      go(fragment('room', response.id));
      return;
    case 'invite':
      await action(type, { room: id, actor: v.actor });
      notice('Specialist invited.');
      break;
    case 'handoff':
      await action(type, { room: id, target: v.target, text: text('text'), job });
      go(fragment('room', v.target));
      notice('Selected context shared.');
      return;
    case 'reassign': {
      const j = byID(s.jobs, id);
      const target = byID(s.agents, v.target);
      if (!target || !(await hosted(target.model || j.model, 'Hand over the current assignment'))) return;
      await action(type, { ...meta, actor: v.actor, target: v.target, text: text('text') });
      frozen.delete(id);
      await readTeam(j);
      notice('New agent assigned to this run.');
      break;
    }
    case 'switch':
      if (!(await hosted(v.model, 'Switch the run to this profile'))) return;
      await action(type, { ...meta, model: v.model });
      notice('Model switched.');
      break;
    case 'revise':
    case 'challenge': {
      const j = byID(s.jobs, id);
      if (type === 'revise' && !(await consentForRun(j.preset, j.model))) return;
      await action(type, { ...meta, brief: text('brief'), text: text('text') });
      notice(type === 'challenge' ? 'Decision requested.' : 'Brief revised.');
      break;
    }
    case 'branch':
      if (!(await consentForRun(v.preset, v.model))) return;
      response = await action(type, {
        ...meta,
        preset: v.preset,
        model: v.model,
        brief: text('brief'),
        cause,
      });
      go(fragment('job', response.id));
      return;
    case 'decide': {
      const d = byID(s.decisions, id);
      const approve = submitter?.name !== 'deny';
      if (!submitter) throw new Error('Choose Approve or Deny.');
      if (approve && !(await confirmAction('Approve this decision?', d.after || d.title, 'Approve'))) return;
      await action(type, { id, approve, text: text('text') });
      notice(approve ? 'Decision approved.' : 'Decision denied.');
      break;
    }
    case 'transfer': {
      const j = byID(s.jobs, id),
        target = text('target');
      if (!/^[a-zA-Z0-9_][a-zA-Z0-9._-]{0,127}$/.test(target) || target === s.node)
        throw new Error('Verify a different destination node ID.');
      if (
        !(await confirmAction(
          target === 'cancel' ? 'Cancel the transfer offer?' : 'Confirm transfer request?',
          target === 'cancel'
            ? 'Keep the assignment on this host. Reconcile the cancellation on the next sync.'
            : 'The current host will pause. Two-way sync confirms the destination before execution changes hands. Destination ' +
                target,
          target === 'cancel' ? 'Keep here' : 'Request transfer',
        ))
      )
        return;
      await action('transfer', { ...meta, target });
      open('Reconcile the room', continuity.syncGuide(state, j.room));
      continuity.prepareSync(state, sheet);
      return;
    }
    case 'resolve': {
      if (
        !(await confirmAction(
          'Keep the ' + v.target + ' revision?',
          'Check the selected revision before resuming and synchronize the room again to propagate your choice.',
          'Keep revision',
        ))
      )
        return;
      const fresh = await (await request('conflicts')).json();
      if (JSON.stringify(fresh[id]) !== form.reviewed)
        throw new Error('The conflict changed. Close this sheet and review both revisions again.');
      await action(type, {
        job: id,
        version: fresh[id].current.revision,
        target: v.target,
        text: text('text'),
      });
      notice('Revision kept. Review the run before resuming.');
      break;
    }
    case 'pair': {
      if (!v.owner && !fd.getAll('rooms').length)
        throw new Error('Select at least one room for this device.');
      if (
        v.owner &&
        !(await confirmAction(
          'Grant full owner access?',
          'This device can read private rooms, change settings and approve decisions.',
          'Grant owner access',
        ))
      )
        return;
      response = await action(type, {
        name: text('name'),
        rooms: fd.getAll('rooms'),
        owner: Boolean(v.owner),
      });
      if (!response.token)
        throw new Error('Pairing response unavailable. Revoke the device before trying again.');
      open('Connect your device', settings.showToken(response.token));
      return;
    }
    case 'profile': {
      const codex = v.provider === 'codex';
      const profile = {
        id: id || 'model-' + settings.newId(),
        name: text('name'),
        provider: v.provider,
        model: text('model'),
        effort: v.effort,
        baseURL: codex ? '' : text('baseURL'),
        tools: Boolean(v.tools),
        context: n('context'),
        concurrency: n('concurrency'),
        maxOutput: n('maxOutput'),
        inputPrice: n('inputPrice'),
        outputPrice: n('outputPrice'),
      };
      if (
        id &&
        !(await confirmAction(
          'Update this profile?',
          'Active work using a changed connection may pause until you review it.',
          'Save profile',
        ))
      )
        return;
      await action(type, { profile, key: codex ? '' : text('key') });
      notice('Profile saved. Test its connection before use.');
      break;
    }
    case 'repeat': {
      const schedule = repeatData(s, form, settings);
      const team = await originalTeam(byID(s.jobs, schedule.sourceJob));
      const automatic = !schedule.paused && schedule.trigger !== 'manual';
      if (automatic && !(await approveRepeat(voiceBridge(), schedule, team, true))) return;
      if (!form.isConnected || !state?.me.owner) return;
      await action('schedule', { schedule, ...(automatic && { approve: true }) });
      go('#schedules');
      notice(schedule.paused ? 'Saved paused.' : automatic ? 'Automatic runs enabled.' : 'Saved. Run it when you choose.');
      return;
    }
    case 'schedule': {
      const interval = n('interval'),
        trigger = text('trigger');
      if (interval > 0 && (interval < 60 || interval > 31536000))
        throw new Error('Repeat every 60 to 31,536,000 seconds, or use 0.');
      if (!v.at && !trigger && !v.parent) throw new Error('Pick a time, an event, or a parent schedule.');
      if (!v.paused && !(await consentForRun(v.preset, v.model))) return;
      const schedule = {
        id,
        name: text('name'),
        brief: text('brief'),
        model: v.model,
        room: v.room,
        preset: v.preset,
        zone: text('zone'),
        at: v.at ? settings.instant(v.at, text('zone')) : '',
        interval,
        trigger,
        quietStart: text('quietStart'),
        quietEnd: text('quietEnd'),
        budget: n('budget'),
        notify: text('notify'),
        paused: Boolean(v.paused),
        parent: text('parent'),
      };
      await action(type, { schedule });
      notice('Schedule saved.');
      break;
    }
    case 'agent': {
      const old = byID(s.agents, id);
      if (!old) throw new Error('This agent is unavailable.');
      const agent = {
        ...old,
        model: v.model,
        effort: v.effort,
        memory: v.memory,
        tools: fd.getAll('tools'),
        mission: text('mission'),
        prompt: text('prompt'),
      };
      if (
        agent.tools.length !== old.tools.length &&
        !(await confirmAction(
          'Restrict tools?',
          'Removed capabilities cannot be re-granted from this screen.',
          'Restrict tools',
        ))
      )
        return;
      await action(type, { agent });
      notice('Updated future assignments.');
      break;
    }
    case 'createTeam':
    case 'saveTeam':
    case 'preset': {
      const data =
        type === 'preset'
          ? { definition: JSON.parse(text('definition')) }
          : { job: id, name: text('name'), text: text('text') };
      response = await action(type, data);
      if (type === 'saveTeam') {
        choose(response.id, '');
        notice('Saved a reusable team. Review its access before pressing Go.');
        return;
      }
      showPreset(byID(state.presets, response.id));
      return;
    }
    case 'version':
      await reviewDownload(await portable(id, n('version')));
      return;
    case 'import': {
      const definition = JSON.parse(text('definition'));
      if (!Array.isArray(definition.roles) || !definition.name)
        throw new Error('Supply a team name and roles.');
      definition.id = 'team-' + settings.newId().slice(0, 10);
      definition.version = 1;
      open('Review team', settings.presetForm(definition), true);
      return;
    }
    default:
      return;
  }
  if (!localForm) close();
}
document.addEventListener('submit', async (e) => {
  const f = e.target;
  if (!f.matches('[data-form]')) return;
  e.preventDefault();
  if (pending.has(f)) return;
  pending.add(f);
  f.setAttribute('aria-busy', 'true');
  const buttons = $$('button[type=submit]', f);
  buttons.forEach((b) => (b.disabled = true));
  txt('#sheet-error', '');
  txt('.form-error', '', f);
  try {
    await handleForm(f, e.submitter);
  } catch (err) {
    error(err.message, f);
  } finally {
    pending.delete(f);
    buttons.forEach((b) => (b.disabled = false));
    f.removeAttribute('aria-busy');
  }
});
document.addEventListener('click', async (e) => {
  const link = e.target.closest('a[href^="#"]');
  if (link && !e.metaKey && !e.ctrlKey && !e.shiftKey && !e.altKey) {
    e.preventDefault();
    if (link.hash === '#main') {
      $('#main')?.focus();
      return;
    }
    go(link.hash);
    return;
  }
  const b = e.target.closest('button[data-action]');
  if (!b || b.disabled || pending.has(b)) return;
  pending.add(b);
  try {
    await click(b);
  } catch (err) {
    error(err.message);
  } finally {
    pending.delete(b);
  }
});
document.addEventListener('input', (e) => {
  const c = e.target;
  if (c.id === 'brief') draft.brief = c.value;
  if (c.form?.dataset.form === 'profile') {
    if (['key', 'baseURL'].includes(c.name)) resetCatalog(c.form);
    if (c.name === 'model') profileEfforts(c.form);
  }
  if (c.name === 'officeSearch') search(c.value);
  if (c.name === 'jobSearch') filterJobs();
  if (c.name === 'scrub') seek(Number(c.value));
});
document.addEventListener('change', async (e) => {
  const c = e.target;
  if (c.dataset.feedback) {
    feedback.configure(c.dataset.feedback, c.checked);
    const playKey = $('[data-action=previewSound]', sheet);
    if (playKey) playKey.disabled = !feedback.options.sound && !feedback.options.haptics;
  }
  if (c.name === 'appearance') feedback.play('switch');
  if (c.name === 'model' && c.closest('.composer')) {
    draft.model = c.value;
    mount($('#brief-area'), office.composer(state, draft));
    $('.model-choice select')?.focus();
  }
  if (c.name === 'compare') {
    play.compare = c.value;
    readTeam(byID(state.jobs, c.value));
    render({ preserve: true });
  }
  if (c.name === 'jobFilter') filterJobs();
  if (c.name === 'target') updateRecipient();
  if (c.name === 'provider' && c.form?.dataset.form === 'profile') setupProvider(c.form, true);
  if (c.name === 'sources' && c.files?.length && c.form?.dataset.form === 'attachments') {
    const form = c.form;
    try {
      const next = await files.readSources(Array.from(c.files), files.readPaths(form, reviewing));
      if (!form.isConnected) return;
      reviewing = next;
      open('Attach source files', files.attachmentSheet(reviewing), true);
    } catch (e) {
      c.value = '';
      error(e.message, form);
    }
  }
  if (c.name === 'file' && c.files?.[0] && c.form?.dataset.form === 'import') {
    if (c.files[0].size > 500000) {
      error('Choose a JSON file smaller than 500 KB.');
      return;
    }
    try {
      c.form.elements.definition.value = await c.files[0].text();
    } catch {
      error('The file could not be read.');
    }
  }
});
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && document.body.classList.contains('menu-open')) menu(false);
  if (!state || sheet.open || ask.open) return;
  if (e.key === 'Enter' && (e.metaKey || e.ctrlKey) && ['brief', 'roomtext'].includes(e.target.id)) {
    e.preventDefault();
    e.target.form.requestSubmit();
    return;
  }
  if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
    e.preventDefault();
    choose('director', '');
    return;
  }
  if (e.target.matches('input,select,textarea,[contenteditable]')) return;
  if (e.key === '/' && !e.metaKey && !e.ctrlKey) {
    e.preventDefault();
    $('[data-action=search]')?.click();
  }
});
window.addEventListener('hashchange', () => navigate());
window.addEventListener('online', () => {
  if (state) refresh(true);
});
window.addEventListener('offline', () => setOnline(false));
window.addEventListener('resize', () => menu(document.body.classList.contains('menu-open'), false));
matchMedia('(min-width: 1100px)').addEventListener?.('change', () => {
  if (!state || route.page !== 'job') return;
  const next = getRoute();
  if (next.page !== route.page || next.id !== route.id || next.view === route.view) return;
  stopReplay();
  route = next;
  render({ preserve: true });
});
document.addEventListener('visibilitychange', () => {
  if (document.hidden) {
    disconnectFeed();
    return;
  }
  if (state) {
    connectFeed();
    refresh();
  }
});
window.addEventListener('pagehide', () => {
  disconnectFeed();
  voiceCleanup?.();
  close();
});

async function start() {
  const params = new URL(location.href);
  const hash = new URLSearchParams(location.hash.slice(1));
  pairing = hash.get('pair');
  launchTeam = params.searchParams.get('team') || '';
  setupRequested = params.searchParams.get('setup') === '1';
  if (params.searchParams.get('field-notes') === '1') {
    params.searchParams.delete('field-notes');
    const key = 'agency.field-notes.' + params.pathname;
    try {
      const incoming = JSON.parse(sessionStorage.getItem(key));
      sessionStorage.removeItem(key);
      if (typeof incoming?.brief === 'string' && incoming.brief.length <= 64000 &&
          incoming.time <= Date.now() && Date.now() - incoming.time < 300000) {
        draft.brief = incoming.brief;
      }
    } catch { /* The original tab can still use Copy brief. */ }
    history.replaceState(null, '', params.pathname + params.search + params.hash);
  }
  if (hash.has('pair') || launchTeam || setupRequested) {
    params.searchParams.delete('setup');
    params.searchParams.delete('team');
    if (hash.has('pair')) params.hash = '';
    history.replaceState(null, '', params.pathname + params.search + params.hash);
  }
  if (pairing) {
    try {
      await connect(pairing);
    } catch (e) {
      resetSession(e.message);
    } finally {
      pairing = '';
    }
  } else await refresh();
}
start().catch((e) => resetSession(e.message));

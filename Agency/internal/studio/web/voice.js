import {
  h,
  $,
  mount,
  txt,
  icon,
  field,
  select,
  area,
  checkbox,
  profileOptions,
  agentOptions,
  byID,
  stamp,
  submit,
  errorHTML,
  short,
} from './ui.js';
import { connectLive } from './live.js';
import { deviceVoices, preferredVoice, speakOnDevice, chooseDeviceVoice } from './device-voices.js';
import { floatDirector } from './voice-surface.js';

const button = (name, label, ic = '', id = '', style = 'soft', disabled = false) =>
  h`<button type="button" class="btn ${style}" data-v="${name}" data-id="${id}" ${disabled && h`disabled`}>${ic && icon(ic, 17)} ${label}</button>`;
const only = (name, label, ic, id = '', active = false) =>
  h`<button type="button" class="ib" data-v="${name}" data-id="${id}" title="${label}" aria-label="${label}" ${active && h`aria-pressed="true"`}>${icon(ic)}</button>`;
const providerOf = (id) => id?.split(':')[0] || 'local';
const jsonPost = (data, signal) => ({
  method: 'POST',
  headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify(data),
  signal,
});
const read = (bridge, path, signal) => bridge.request('voice/' + path, { signal }).then((r) => r.json());
const failureText = (e) => (e.name === 'AbortError' ? '' : e.message);
export function voiceSettings(el, s, bridge) {
  const controller = new AbortController(),
    { signal } = controller;
  let prefs,
    list = [],
    cursor = '',
    source = 'local',
    filter = '',
    favorites = false,
    requestNr = 0,
    showPublic = false;
  let previewController,
    stopAudio,
    designFiles = [],
    nextByProvider = {};
  const player = new Audio();
  const providerLabel = (id) => byID(prefs.providers, id)?.name || id;
  const fail = (e) => {
    if (el.isConnected && failureText(e)) txt('#voice-error', failureText(e), el);
  };
  const ready = async () => {
    prefs = await read(bridge, 'settings', signal);
    if (signal.aborted) return;
    source = prefs.providers.some((p) => p.id === source && p.ready) ? source : 'local';
    show();
    if (source === 'local' && byID(prefs.providers, 'local')?.ready) await load().catch(fail);
  };
  const show = () => {
    const localSpeech = deviceVoices();
    const browserVoice = byID(localSpeech, preferredVoice(s));
    const voices = [
      ...new Set(
        [prefs.voice, ...Object.values(prefs.assignments), ...prefs.favorites, 'local:default'].filter(
          Boolean,
        ),
      ),
    ];
    const models = profileOptions(bridge.current());
    const owner = Boolean(s.me.owner);
    const selected = byID(prefs.providers, source);
    mount(
      el,
      h`<div class="stack voice-settings">
       <div class="between"><h2>Director voice</h2>${button('talk', 'Talk', 'phone', '', 'solid')}</div>
       <p>Routes stay on ${s.host} unless you select a hosted service. Spoken answers are synthetic. The Director asks before assigning work.</p>
       <div id="voice-error" class="form-error" role="alert"></div><div id="voice-update" role="status"></div>
       ${
         owner &&
         h`<form class="stack voice-config" data-voice="lanes"><div class="cols">
         ${select('fast', 'Speaking model', models, prefs.fast || models.find(([, , blocked]) => !blocked)?.[0])}
         ${select('deep', 'Parallel reasoning', [['', 'Off'], ...models], prefs.deep)}
         ${select(
           'stt',
           'Speech recognition',
           prefs.providers.filter((p) => p.stt).map((p) => [p.id, p.name, !p.ready]),
           prefs.stt,
         )}
         ${select(
           'voice',
           'Director voice',
           [...localSpeech.map((v) => [v.id, v.name + ' · This device']), ...voices.map((v) => [v, v])],
           browserVoice?.id || prefs.voice,
         )}
       </div><div class="actions">${submit('Save voice routes', 'check')}</div></form>`
       }
       <section class="stack"><h2>Connections</h2>
        <div class="voice-connections">${prefs.providers.map(
          (
            p,
          ) => h`<details class="voice-connector"><summary>${p.name}<span class="status ${p.ready ? 'done' : 'paused'}"><i></i>${p.ready ? 'Available' : p.configured ? 'Local policy' : 'Not connected'}</span></summary>
          <div class="stack"><p>${p.detail}</p>
          ${p.id !== 'local' && owner && h`<form class="stack" data-voice="key" data-id="${p.id}">${field('key', 'API key', '', { type: 'password', autocomplete: 'new-password', required: true, placeholder: 'Stored by the host' })}<div class="actions">${submit(p.configured ? 'Update key' : 'Connect', 'lock')}${p.configured && button('removeKey', 'Forget key', 'close', p.id, 'danger')}</div></form>`}
          ${owner && tuning(p, prefs.options[p.id] || {})}
         </div></details>`,
        )}</div></section>
       <section class="stack">
        <h2>Voice library</h2>
        <form class="library-search" data-voice="search">
           ${select('source', 'Library', [...prefs.providers.map((p) => [p.id, p.name, !p.ready]), ['all', 'All connected libraries', !prefs.providers.some((p) => p.ready)]], source)}
           ${field('filter', 'Search voices', filter, { type: 'search', placeholder: 'Name, language or style' })}
           ${submit('Search', 'search', 'outline')}
        </form>
        ${source === 'all' && h`<small>Search sends the query to all enabled libraries. Results remain grouped by provider.</small>`}
        <div class="actions">
         ${button('favorites', favorites ? 'Show library' : 'Favorites', 'star', '', 'soft')}
         ${source === 'fish' && button('public', showPublic ? 'My Fish voices' : 'Browse public voices', 'team')}
         ${owner && selected?.design && selected?.ready && button('design', 'Design a voice', 'wave', source, 'outline')}
         ${button('stopPreview', 'Stop playback', 'stop')}
        </div>
        <div id="design"></div>
        <div class="voice-list" id="voice-list"></div>
       </section>
       ${
         owner &&
         h`<section class="stack"><h2>Voice assignments</h2>
         ${Object.entries(prefs.assignments).map(([a, v]) => h`<div class="between"><span><b>${byID(s.agents, a)?.name || a}</b> · ${v}</span>${button('unassign', 'Clear', 'close', a)}</div>`)}
         ${!Object.keys(prefs.assignments).length && h`<p>Choose a voice in the library and assign it to any specialist.</p>`}
       </section>`
       }
    </div>`,
    );
    renderList();
  };
  function tuning(p, o) {
    const num = (name, label, lo, hi) =>
      field(name, label, o[name] ?? '', {
        type: 'number',
        min: lo,
        max: hi,
        step: 0.01,
        placeholder: 'Default',
      });
    return h`<form class="stack" data-voice="options" data-id="${p.id}">
      ${select(
        'model',
        'Synthesis model',
        p.models.map((m) => [m, m]),
        o.model,
      )}
      <div class="cols">
       ${p.id !== 'openai' && num('speed', 'Speed', 0.8, 1.2)}
       ${p.id === 'elevenlabs' && [num('stability', 'Stability', 0, 1), num('similarity', 'Similarity', 0, 1)]}
       ${p.id === 'fish' && [num('temperature', 'Temperature', 0.1, 1), num('topP', 'Top P', 0.1, 1)]}
      </div><div class="actions">${submit('Save tuning', 'check', 'soft')}</div>
    </form>`;
  }
  function renderList() {
    if (!prefs) return;
    const items = favorites
      ? prefs.favorites.map((id) => byID(list, id) || { id, name: id, provider: providerOf(id) })
      : list;
    mount(
      $('#voice-list', el),
      h`${items.map((v) => {
        const fav = prefs.favorites.includes(v.id);
        return h`<div class="voice-item"><div class="voice-name"><b>${v.name}</b><small>${providerLabel(v.provider)} ${v.language} ${short(v.description, 110)}</small></div>
        <div class="actions">
         ${only('preview', 'Preview ' + v.name, 'play', v.id)}
         ${s.me.owner && only('favorite', fav ? 'Remove ' + v.name + ' from favorites' : 'Add ' + v.name + ' to favorites', 'star', v.id, fav)}
         ${s.me.owner && button('assign', 'Assign', 'team', v.id)}
        </div></div>`;
      })}
    ${!items.length && h`<p class="note">${favorites ? 'No favorites saved.' : 'Search an available library for voices.'}</p>`}
    ${cursor && !favorites && button('more', 'More voices', 'down')}`,
    );
  }
  async function load(more = false) {
    const id = ++requestNr;
    const targets = prefs.providers.filter(
      (p) => p.ready && (source === 'all' || source === p.id) && (!more || nextByProvider[p.id]),
    );
    if (!targets.length) throw new Error('Connect this service and check the routing policy first.');
    txt('#voice-update', 'Looking up voices…', el);
    const results = await Promise.allSettled(
      targets.map((p) => {
        const query = new URLSearchParams({
          provider: p.id,
          q: filter,
          cursor: more ? nextByProvider[p.id] : '',
          public: String(showPublic && source === 'fish'),
        });
        return read(bridge, 'voices?' + query, signal);
      }),
    );
    if (id !== requestNr || signal.aborted) return;
    if (!more) {
      list = [];
      nextByProvider = {};
    }
    const failures = [];
    results.forEach((result, i) => {
      const provider = targets[i];
      if (result.status === 'rejected') {
        failures.push(provider.name + ' · ' + result.reason.message);
        return;
      }
      const page = result.value;
      list.push(...(page.voices || []));
      nextByProvider[provider.id] = page.next || '';
    });
    list = [...new Map(list.map((v) => [v.id, v])).values()].sort((a, b) =>
      a.provider.localeCompare(b.provider),
    );
    cursor = Object.values(nextByProvider).find(Boolean) || '';
    favorites = false;
    renderList();
    txt('#voice-update', list.length + ' voices loaded.', el);
    txt('#voice-error', failures.join(' · '), el);
    txt('[data-v=favorites]', 'Favorites', el);
  }
  const update = async (data) => {
    const latest = await bridge.post('voice/settings', data, signal);
    prefs = latest?.providers ? latest : await read(bridge, 'settings', signal);
    show();
    txt('#voice-update', 'Voice preferences saved.', el);
  };
  const stop = (release = false) => {
    previewController?.abort();
    stopAudio?.();
    player.pause();
    player.removeAttribute('src');
    if (release) {
      for (const url of designFiles) URL.revokeObjectURL(url);
      designFiles = [];
    }
    el.querySelectorAll('audio').forEach((a) => a.pause());
  };
  async function preview(id) {
    stop();
    const v = byID(list, id);
    if (
      providerOf(id) !== 'local' &&
      !v?.preview &&
      !(await bridge.confirmAction(
        'Synthesize a sample?',
        'This voice lacks a free preview. Synthesizing a sample can consume credits from ' +
          providerLabel(providerOf(id)) +
          '.',
        'Use hosted voice',
      ))
    )
      return;
    previewController = new AbortController();
    const res = await bridge.request(
      'voice/speak',
      jsonPost(
        { voice: id, text: 'Agency. Your intent, multiplied.', preview: !!v?.preview },
        previewController.signal,
      ),
    );
    const u = URL.createObjectURL(await res.blob());
    stopAudio = () => URL.revokeObjectURL(u);
    player.src = u;
    player.onended = stopAudio;
    await player.play();
  }
  el.addEventListener(
    'change',
    (e) => {
      if (e.target.name === 'source') {
        source = e.target.value;
        list = [];
        cursor = '';
        nextByProvider = {};
        filter = '';
        favorites = false;
        showPublic = false;
        requestNr++;
        show();
      }
    },
    { signal },
  );
  el.addEventListener(
    'click',
    async (e) => {
      const target = e.target.closest('[data-v]');
      if (!target || target.disabled) return;
      target.disabled = true;
      const { v, id } = target.dataset;
      txt('#voice-error', '', el);
      try {
        switch (v) {
          case 'talk':
            await conversation(bridge, 'desk');
            break;
          case 'favorites':
            favorites = !favorites;
            renderList();
            $('[data-v=favorites]', el).textContent = favorites ? 'Show library' : 'Favorites';
            break;
          case 'favorite':
            await update({ favorite: id });
            break;
          case 'more':
            await load(true);
            break;
          case 'public':
            showPublic = !showPublic;
            filter = '';
            list = [];
            show();
            await load();
            break;
          case 'removeKey':
            if (
              await bridge.confirmAction(
                'Clear credential?',
                'The host will remove this stored voice credential. Environment credentials may remain available.',
                'Forget key',
                true,
              )
            ) {
              await bridge.post('voice/key', { provider: id, key: '' }, signal);
              await ready();
            }
            break;
          case 'preview':
            await preview(id);
            break;
          case 'stopPreview':
            stop();
            break;
          case 'unassign':
            await update({ agent: id, assigned: '' });
            break;
          case 'assign': {
            bridge.open(
              'Assign voice',
              h`<form class="stack"><p>${byID(list, id)?.name || id}</p>${select('who', 'Voice for', [['', 'Director conversation'], ...agentOptions(s)], '')}${submit('Assign', 'check')}</form>`,
            );
            const f = $('form', bridge.root);
            f.onsubmit = async (evt) => {
              evt.preventDefault();
              const agent = f.elements.who.value;
              try {
                await update(agent ? { agent, assigned: id } : { voice: id });
                if (!agent) {
                  chooseDeviceVoice(s, '');
                  show();
                }
                bridge.close();
              } catch (err) {
                txt('#sheet-error', err.message);
              }
            };
            break;
          }
          case 'design':
            mount(
              $('#design', el),
              h`<form data-voice="design" data-id="${id}" class="stack prompt-box">
          ${area('description', 'Voice description', '', 'Describe an original voice and its delivery.', 3)}
          ${area('text', 'Sample text (optional)', '', '', 3, false)}${submit('Generate samples', 'wave')}
          <div id="samples"></div></form>`,
            );
            break;
        }
      } catch (err) {
        fail(err);
      } finally {
        target.disabled = false;
      }
    },
    { signal },
  );
  el.addEventListener(
    'submit',
    async (e) => {
      const f = e.target;
      if (!f.dataset.voice) return;
      e.preventDefault();
      const btn = $('[type=submit]', f);
      if (btn.disabled) return;
      btn.disabled = true;
      txt('#voice-error', '', el);
      const data = Object.fromEntries(new FormData(f)),
        provider = f.dataset.id;
      try {
        switch (f.dataset.voice) {
          case 'lanes': {
            const choice = data.voice;
            if (providerOf(choice) === 'device') delete data.voice;
            await update(data);
            chooseDeviceVoice(s, choice);
            show();
            txt('#voice-update', 'Voice preferences saved.', el);
            break;
          }
          case 'key':
            await bridge.post('voice/key', { provider, key: data.key.trim() }, signal);
            f.reset();
            await ready();
            break;
          case 'search':
            source = data.source;
            filter = data.filter.trim();
            await load();
            break;
          case 'options': {
            const opts = { model: data.model };
            for (const [k, v] of Object.entries(data)) if (k !== 'model' && v !== '') opts[k] = Number(v);
            await update({ options: { [provider]: opts } });
            break;
          }
          case 'design': {
            if (
              !(await bridge.confirmAction(
                'Generate voice samples?',
                'The description and sample text will go to ' +
                  providerLabel(provider) +
                  '. This request can consume paid credits.',
                'Generate',
              ))
            )
              return;
            const r = await bridge.post(
              'voice/design',
              { provider, description: data.description, text: data.text },
              signal,
            );
            stop(true);
            mount(
              $('#samples', el),
              h`${(r.previews || []).map((sample, i) => {
                const url = URL.createObjectURL(
                  new Blob([Uint8Array.from(atob(sample.audio), (c) => c.charCodeAt(0))], {
                    type: sample.type,
                  }),
                );
                designFiles.push(url);
                return h`<audio controls src="${url}" aria-label="Voice sample ${i + 1}"></audio>`;
              })}`,
            );
            break;
          }
        }
      } catch (err) {
        fail(err);
      } finally {
        btn.disabled = false;
      }
    },
    { signal },
  );
  ready().catch((e) => {
    if (!signal.aborted) mount(el, errorHTML(e.message));
  });
  return () => {
    controller.abort();
    stop(true);
  };
}

import { voiceBand } from './voice-band.js';
import { capture, detector, inputRMS, listen, pcmPlayer, playReply, sse } from './speech.js';

// Short-lived, room-scoped conversation. Audio never dispatches a job. The
// caller can promote a final utterance into a brief or an explicit revision.
export async function conversation(api, room = 'desk', job = '', origin = null) {
  const state = api.current();
  if (!state.rooms.some((r) => r.id === room)) room = state.rooms[0]?.id;
  if (!room) throw new Error('Select a room you can access before speaking.');
  const life = new AbortController(),
    { signal } = life;
  const address = { room, job: job || '', session: 'director' };
  let revision = 0,
    ctx,
    band,
    destination,
    surface,
    mic,
    native,
    source,
    player,
    gate,
    sttPending = false,
    stream,
    audio;
  let cfg,
    history = [],
    pending = { user: '', fast: '', deep: '' },
    draft = '',
    active = false,
    pendingCut = null;
  let playing = false,
    disposed = false,
    closing = false,
    accepted = '',
    speakQueue = Promise.resolve(),
    recognitionQueue = [];
  let requestGeneration = 0,
    micReady = false,
    heardAt = 0,
    latency = null,
    utterancePlayback = 0;
  const client = api.root;
  const el = (id) => $('#' + id, client);
  const live = (id, text) => {
    if (!disposed) txt('#' + id, text, client);
  };
  const activity = (text) => live('voice-activity', text);
  const err = (error) => {
    if (!disposed && failureText(error)) {
      if (micReady) {
        closeMic();
        quiet();
      }
      live('talk-error', failureText(error));
      activity('Check connection');
    }
  };
  const config = () => Object.fromEntries(new FormData(el('talk-options')));
  const endpoint = 'transcript?' + new URLSearchParams({ room, session: 'director' });
  const report = () => {
    const rows = history.map((e) => {
      const who =
        e.kind === 'transcript'
          ? 'You'
          : e.kind === 'stale'
            ? 'Interrupted'
            : e.kind === 'error'
              ? 'Unavailable'
              : e.lane === 'deep'
                ? 'Review'
                : 'Director';
      return h`<article class="utterance ${e.kind}"><small>${who} ${e.at && stamp(e.at)} ${e.latencyMs > 0 && h` · ${e.latencyMs} ms`}</small><p>${e.text}</p></article>`;
    });
    const liveRows = Object.entries(pending)
      .filter(([, v]) => v)
      .map(
        ([lane, text]) =>
          h`<article class="utterance pending"><small>${lane === 'user' ? 'Hearing you' : lane === 'deep' ? 'Review in progress' : 'Provisional reply'}</small><p>${text}</p></article>`,
      );
    const target = el('voice-history');
    if (!target) return;
    const scroll = target.scrollHeight - target.scrollTop - target.clientHeight <= 78;
    mount(
      target,
      rows.length || liveRows.length
        ? h`${rows}${liveRows}`
        : h`<p>Ask a question or describe an assignment. Work changes are yours to confirm.</p>`,
    );
    if (scroll) target.scrollTop = target.scrollHeight;
    el('promote').hidden = !draft || active;
  };
  const replaceHistory = (data) => {
    revision = data.revision;
    history = data.events || [];
    draft = history.filter((e) => e.kind === 'transcript').at(-1)?.text || '';
    pending = { user: '', fast: '', deep: '' };
    report();
    if (el('voice-history')) el('voice-history').scrollTop = el('voice-history').scrollHeight;
  };
  function quiet() {
    ++utterancePlayback;
    audio?.abort();
    audio = undefined;
    player?.stop();
    band?.interrupt();
    if (!mic) api.feedback?.voice(false);
    playing = false;
    speakQueue = Promise.resolve();
  }
  async function cut(remote = true) {
    const inFlight = active || playing || player?.playing();
    ++requestGeneration;
    quiet();
    native?.interrupt();
    stream?.abort();
    stream = undefined;
    active = false;
    pending = { user: '', fast: '', deep: '' };
    if (!disposed) report();
    if (inFlight && revision && remote && !native) {
      const old = revision;
      pendingCut = api.post('voice/interrupt', { ...address, revision: old }).catch(() => {});
      await pendingCut;
      pendingCut = null;
      if (!disposed && old === revision && !active) {
        history.push({
          kind: 'stale',
          text: 'Interrupted. Earlier partial results were dropped.',
          revision: old,
        });
        report();
      }
    }
  }
  function closeMic() {
    const wasReady = micReady;
    mic?.abort();
    mic = null;
    micReady = false;
    source?.close();
    source = null;
    native?.close();
    native = null;
    gate = null;
    sttPending = false;
    recognitionQueue = [];
    band?.capture(false);
    if (!disposed) surface?.dock();
    api.feedback?.voice(false);
    if (wasReady && !disposed) api.feedback?.play('dock');
    if (!disposed) {
      live('mic-text', 'Start voice');
      el('start-mic')?.classList.remove('listening');
      el('start-mic')?.setAttribute('aria-pressed', 'false');
      if (el('meter')) el('meter').value = 0;
      if (el('talk-options'))
        el('talk-options')
          .querySelectorAll('select,input')
          .forEach((x) => (x.disabled = false));
      if (el('text-turn')) el('text-turn').hidden = false;
      activity('Microphone off');
    }
  }
  function cleanup() {
    disposed = true;
    surface?.dispose();
    client.classList.remove('direct-connect');
    origin?.removeAttribute('aria-busy');
    cut(false);
    closeMic();
    life.abort();
    ctx?.close().catch(() => {});
  }
  if (origin) {
    origin.setAttribute('aria-busy', 'true');
    client.classList.add('direct-connect');
  }
  if (origin) api.feedback?.play('lift');
  api.open(
    'Talk to the Director',
    h`<div class="stack talk"><p>Connecting to ${state.host}…</p></div>`,
    true,
    cleanup,
  );
  try {
    const [prefs, data] = await Promise.all([read(api, 'settings', signal), read(api, endpoint, signal)]);
    if (disposed) return;
    cfg = prefs;
    const models = profileOptions(state);
    const available = cfg.providers.filter((p) => p.ready && p.stt);
    const onDevice = deviceVoices();
    const preferred = byID(onDevice, preferredVoice(state));
    const outputVoices = [
      ...new Set([cfg.voice, 'local:default', ...cfg.favorites, ...Object.values(cfg.assignments)]),
    ].filter((id) => id && byID(cfg.providers, providerOf(id))?.ready);
    const nativeAvailable = byID(cfg.providers, 'openai')?.ready;
    mount(
      $('.talk', client),
      h`
      <div class="talk-top"><div><h3>${byID(state.rooms, room)?.name}</h3><small>${state.host} · ${cfg.localOnly ? 'Local only' : 'Check routes before speaking'}</small></div>
       ${only('reconnect', 'Reload transcript', 'refresh')}</div>
      <form id="talk-options"><details class="advanced"><summary>Voice &amp; reasoning routes</summary><div class="stack">
        <div class="cols">${select('fast', 'Speaking model', models, cfg.fast || models.find(([, , blocked]) => !blocked)?.[0])}
        ${select('deep', 'Parallel review', [['', 'Off'], ...models], cfg.deep)}</div>
        <div class="cols">${select('stt', 'Microphone route', [...available.map((p) => [p.id, p.name]), ...(nativeAvailable ? [['native', 'OpenAI GPT-Live · direct']] : []), ['', 'Text only']], cfg.stt)}
        ${select('voice', 'Spoken replies', [['', 'Text only'], ...onDevice.map((v) => [v.id, v.name + ' · This device']), ...outputVoices.map((v) => [v, v])], preferred?.id || cfg.voice)}</div>
        ${checkbox('fallback', 'Use local speech if hosted synthesis is unavailable')}
        <p class="note">Direct Live uses its own voice and speaking model. Separate review requires a selected model. All other routes keep your model choices.</p>
        <a href="#settings=voice" class="link">Manage voices ${icon('upRight', 15)}</a>
      </div></details></form>
      <div class="voice-instrument">
       <div class="voice-center">
        <button id="start-mic" class="voice-cradle voice-switch" type="button" data-v="start" aria-pressed="false" aria-label="Start voice">
          ${icon('phone', 23)}
          <canvas id="voice-band" aria-hidden="true"></canvas>
        </button>
        <div><b id="mic-text">Start voice</b><span role="status" id="voice-activity">Microphone off</span>
        <meter id="meter" value="0" min="0" max=".15" aria-label="Microphone level"></meter></div>
        ${button('interrupt', 'Interrupt', 'stop', '', 'outline')}
       </div>
      </div>
      <p class="note">${icon('lock', 15)} Your transcript stays in this room. Tap the floating strip or press Escape to stop the microphone.</p>
      <div id="talk-error" role="alert" class="form-error"></div>
      <div id="voice-history" role="region" aria-label="Director conversation" tabindex="0"></div>
      <div class="actions" id="promote" hidden>
       ${button('brief', 'Use my words as a brief', 'edit')}
       ${button('assign', 'Assign to this room', 'team')}
       ${job && button('revision', 'Review as revision', 'branch')}
      </div>
      <form id="text-turn" class="actions"><label><span class="sr">Ask the Director</span><input name="text" required autocomplete="off" placeholder="Type to the Director…"></label>${submit('Send', 'send')}</form>
      <p class="note" id="latency">Speaking is conversational. Parallel review is advisory.</p>
    `,
    );
    replaceHistory(data);
    band = voiceBand(el('voice-band'), signal);
  } catch (e) {
    if (!disposed) {
      client.classList.remove('direct-connect');
      origin?.removeAttribute('aria-busy');
    }
    if (!disposed)
      mount(
        $('.talk', client),
        h`${errorHTML(e.message)}${button('reload', 'Reconnect', 'refresh')}${button('fallback', 'Write a brief', 'edit')}`,
      );
    $('.talk', client)?.addEventListener(
      'click',
      (e) => {
        const b = e.target.closest('[data-v]');
        if (b?.dataset.v === 'reload') conversation(api, room, job);
        if (b?.dataset.v === 'fallback') api.close();
      },
      { signal },
    );
    return;
  }
  async function audioContext() {
    if (!window.AudioContext)
      throw new Error('Audio is unavailable in this browser. Type a request instead.');
    if (!ctx || ctx.state === 'closed') {
      ctx = new AudioContext();
      destination = band?.attach(ctx) ?? ctx.destination;
      player = pcmPlayer(ctx, destination, (started) => {
        band?.speak(started);
        if (native && micReady) activity(started ? 'Director speaking' : 'Listening');
      });
    }
    if (ctx.state === 'suspended') await ctx.resume();
    return ctx;
  }
  // Obtain consent per connection or configuration, never per generated token.
  let runningOptions;
  async function consent(options, recording) {
    const useNative = recording && options.stt === 'native';
    const routes = new Set();
    options.localOnly = !useNative;
    if (useNative) {
      if (!options.deep) throw new Error('Choose a parallel review model before starting direct Live.');
      routes.add('OpenAI GPT-Live');
    }
    if (!useNative && recording && options.stt && options.stt !== 'local')
      routes.add(byID(cfg.providers, options.stt)?.name);
    if (!useNative && options.voice && !['local', 'device'].includes(providerOf(options.voice)))
      routes.add(byID(cfg.providers, providerOf(options.voice))?.name);
    for (const id of [!useNative && options.fast, options.deep].filter(Boolean)) {
      const p = byID(api.current().profiles, id);
      if (!p) throw new Error('A voice model is unavailable. Choose another profile.');
      if (!p.local || p.inputPrice > 0 || p.outputPrice > 0) {
        options.localOnly = false;
        routes.add(p.name);
      }
    }
    // The dedicated direct Live session has its own explicit streaming consent.
    // Ordinary hosted dictation returns to an editable draft before inference.
    options.review = recording && !useNative && routes.size > 0;
    if (!routes.size) return true;
    if (cfg.localOnly) throw new Error('Hosted voice is disabled for this office.');
    const key = JSON.stringify([options, recording]);
    if (useNative || key !== accepted) {
      const message = useNative
        ? 'This streams live microphone audio to OpenAI. The delegated review result and room context can also go to OpenAI.'
        : 'This shares relevant text, room context or speech with ' +
          [...routes].join(' and ') +
          '.' +
          (options.review ? ' Review the transcript before sending it to a model.' : '');
      if (
        !(await api.confirmAction(
          'Connect hosted voice?',
          message + ' Provider usage charges may apply. Approve for this session only.',
          'Connect',
        ))
      )
        return false;
      accepted = key;
    }
    return true;
  }
  function speak(text, options, rev) {
    if (!options.voice || !text || (!ctx && providerOf(options.voice) !== 'device') || native) return;
    const current = utterancePlayback;
    speakQueue = speakQueue
      .then(async () => {
        if (disposed || closing || current !== utterancePlayback || rev !== revision) return;
        const request = new AbortController();
        audio = request;
        if (providerOf(options.voice) === 'device') {
          playing = true;
          api.feedback?.voice(true);
          await speakOnDevice(options.voice, short(text, 1450), request.signal, () => {
            if (disposed || current !== utterancePlayback) return;
            band?.speak(true);
            activity('Speaking on this device');
          });
          if (current === utterancePlayback) {
            band?.speak(false);
            if (!micReady) api.feedback?.voice(false);
            playing = false;
            if (!active) activity(micReady ? 'Listening' : 'Microphone off');
          }
          return;
        }
        const response = await api.request(
          'voice/speak',
          jsonPost(
            {
              room,
              session: address.session,
              revision: rev,
              text: short(text, 1450),
              voice: options.voice,
              ...(options.fallback && { fallback: 'local:default' }),
            },
            request.signal,
          ),
        );
        if (current !== utterancePlayback || rev !== revision) return;
        const actual = response.headers.get('X-Agency-Voice') || options.voice;
        playing = true;
        api.feedback?.voice(true);
        await playReply(
          ctx,
          response,
          request.signal,
          () => {
            if (disposed || current !== utterancePlayback) return;
            band?.speak(true);
            activity('Speaking · ' + actual);
            if (heardAt)
              live(
                'latency',
                'First playback ' +
                  Math.round(performance.now() - heardAt) +
                  ' ms after your turn. Synthetic speech via ' +
                  actual +
                  '.',
              );
          },
          destination,
        );
        if (current === utterancePlayback) {
          band?.speak(false);
          if (!micReady) api.feedback?.voice(false);
          playing = false;
          if (!active) activity(micReady ? 'Listening' : 'Microphone off');
        }
      })
      .catch((e) => {
        if (current === utterancePlayback) {
          band?.interrupt();
          if (!micReady) api.feedback?.voice(false);
          playing = false;
          err(e);
        }
      });
  }
  function event(e, options) {
    if (disposed) return;
    if (e.revision && e.revision < revision) return;
    if (e.revision) revision = e.revision;
    const lane = e.lane || 'fast';
    if (e.kind === 'transcript') {
      if (e.text) draft = e.text;
      pending.user = '';
      history.push(e);
      activity('Thinking…');
    } else if (e.kind === 'delta') {
      pending[lane] = (pending[lane] || '') + e.text;
      activity(lane === 'deep' ? 'Reviewing…' : lane === 'user' ? 'Listening…' : 'Replying…');
    } else if (e.kind === 'final') {
      pending[lane] = '';
      history.push(e);
      if (lane === 'fast' && !native) speak(e.text, options, e.revision);
    } else if (e.kind === 'error') {
      pending[lane] = '';
      history.push(e);
      err(new Error(e.text || 'Voice turn failed.'));
    } else if (e.kind === 'stale') {
      pending = { user: '', fast: '', deep: '' };
      quiet();
      history.push(e);
      activity('Interrupted');
    } else if (e.kind === 'done') {
      latency = e.latencyMs;
      live(
        'latency',
        'Turn ' + (latency || Math.round(performance.now() - heardAt)) + ' ms. Parallel review is advisory.',
      );
      if (!playing && !player?.playing()) activity(micReady ? 'Listening' : 'Microphone off');
    }
    report();
  }
  async function turn(text) {
    const options = micReady ? runningOptions : config();
    if (!text.trim() || disposed || native) return;
    if (!options.fast) throw new Error('Choose a speaking model first.');
    if (!micReady && !(await consent(options, false))) {
      if (el('text-turn')) el('text-turn').elements.text.value = text;
      return;
    }
    if (options.voice && providerOf(options.voice) !== 'device' && !ctx) {
      try {
        await audioContext();
      } catch {
        options.voice = '';
      }
    }
    if (active || playing) await cut();
    if (pendingCut) await pendingCut;
    if (disposed) return;
    const mine = ++requestGeneration;
    const call = new AbortController();
    stream = call;
    active = true;
    heardAt = performance.now();
    live('talk-error', '');
    activity('Thinking…');
    let done = false;
    try {
      const result = await api.request(
        'voice/turn',
        jsonPost(
          {
            ...address,
            text: text.trim(),
            revision,
            fast: options.fast,
            deep: options.deep || '',
            localOnly: options.localOnly === true,
          },
          call.signal,
        ),
      );
      await sse(result.body, (e) => {
        if (mine !== requestGeneration || disposed) return;
        event(e, options);
        if (['done', 'stale'].includes(e.kind)) done = true;
      });
      if (!call.signal.aborted && !done)
        throw new Error('Lost the voice stream. Reload the transcript before continuing.');
    } catch (e) {
      if (!call.signal.aborted) throw e;
    } finally {
      if (mine === requestGeneration) {
        active = false;
        report();
      }
    }
  }
  function micFail(error) {
    if (disposed || error.name === 'AbortError') return;
    closeMic();
    quiet();
    err(error);
  }
  async function startMic() {
    const options = config();
    if (!options.stt) throw new Error('Select a speech recognizer, or type your request below.');
    if (!(await consent(options, true))) return;
    if (disposed || closing) return;
    await cut();
    live('talk-error', '');
    activity('Connecting…');
    api.feedback?.voice(true);
    mic = new AbortController();
    runningOptions = options;
    const local = mic.signal;
    const context = await audioContext();
    if (local.aborted || disposed) return;
    let sink;
    const stopCapture = await capture(
      context,
      (data) => {
        if (!micReady || !sink) return;
        const level = inputRMS(data);
        band?.hear(level);
        el('meter').value = level;
        sink(data, level);
      },
      micFail,
      local,
    );
    if (local.aborted || disposed) {
      stopCapture();
      return;
    }
    if (options.stt === 'native') {
      native = await connectLive({
        ...address,
        deep: options.deep,
        consent: true,
        signal: local,
        onEvent: (e) => event(e, options),
        onPCM: (packet) => player.add(packet),
        onError: micFail,
      });
      if (local.aborted || disposed) {
        native.close();
        return;
      }
      sink = (buffer) => native.send(buffer);
      el('text-turn').hidden = true;
    } else {
      const partial = (text) => {
        pending.user = text;
        report();
      };
      const final = (text) => {
        if (disposed || local.aborted) return;
        sttPending = false;
        partial('');
        if (text.trim()) {
          const routes = [options.fast, options.deep].filter(Boolean);
          const canAutomate = routes.every((id) => {
            const model = byID(api.current()?.profiles, id);
            return model?.local && !model.inputPrice && !model.outputPrice;
          });
          if (options.review || !canAutomate) {
            const field = el('text-turn').elements.text;
            field.value = [field.value.trim(), text.trim()].filter(Boolean).join(' ');
            stopSession();
            activity('Review your words, then choose Send.');
            field.focus();
            return;
          }
          draft = text.trim();
          turn(draft).catch(err);
        } else activity('No speech recognized');
      };
      const stt = byID(cfg.providers, options.stt);
      if (stt?.streaming && options.stt !== 'openai') {
        source = await listen({
          provider: options.stt,
          signal: local,
          onPartial: partial,
          onFinal: final,
          onError: micFail,
        });
      } else {
        source = {
          send: (data) => recognitionQueue.push(data),
          commit: async () => {
            const body = new Blob(recognitionQueue, { type: 'audio/pcm' });
            recognitionQueue = [];
            try {
              const result = await api.request(
                'voice/transcribe?provider=' + encodeURIComponent(options.stt),
                {
                  method: 'POST',
                  body,
                  signal: local,
                },
              );
              final((await result.json()).text || '');
            } catch (e) {
              micFail(e);
            }
          },
          close: () => {
            recognitionQueue = [];
          },
        };
      }
      if (local.aborted || disposed) {
        source.close();
        return;
      }
      gate = detector({
        send: (data) => source?.send(data),
        playing: () => playing,
        onStart: () => {
          cut().catch(err);
          activity('Hearing you…');
        },
        onStop: () => {
          sttPending = true;
          source.commit();
          activity('Transcribing…');
        },
      });
      sink = (data, level) => {
        if (!sttPending && gate) gate.sample(data, level);
      };
    }
    micReady = true;
    band?.capture(true);
    el('talk-options')
      .querySelectorAll('select,input')
      .forEach((x) => (x.disabled = true));
    el('start-mic').classList.add('listening');
    el('start-mic').setAttribute('aria-pressed', 'true');
    live('mic-text', 'Stop voice');
    activity('Listening');
    if (band) surface.fly();
  }
  const dialog = $('.talk', client);
  function stopSession() {
    cut().catch(err);
    closeMic();
    accepted = '';
  }
  surface = floatDirector(
    client,
    dialog,
    signal,
    stopSession,
    () => {
      cut().catch(err);
      activity('Listening');
    },
    origin,
  );
  // Audio release is synchronous. Only the visual dismissal follows the
  // return to the panel. A second dismissal is always immediate.
  function dismiss(event) {
    if (disposed || closing || !band) return;
    if (micReady) {
      event.preventDefault();
      event.stopPropagation();
      stopSession();
      return;
    }
    if (!mic && !playing && !player?.playing() && !active) return;
    closing = true;
    cut().catch(err);
    closeMic();
    const finish = () => {
      if (!disposed && dialog.isConnected) api.close();
    };
    if (band.land(finish)) {
      event.preventDefault();
      event.stopPropagation();
      dialog.inert = true;
      // A lost display or backgrounded tab may not issue a final animation frame.
      const timer = setTimeout(finish, 520);
      signal.addEventListener('abort', () => clearTimeout(timer), { once: true });
    }
  }
  client.addEventListener('cancel', dismiss, { signal });
  client.addEventListener(
    'click',
    (event) => {
      if (event.target.closest('[data-action=close]')) dismiss(event);
    },
    { signal, capture: true },
  );
  dialog.addEventListener(
    'click',
    async (e) => {
      const target = e.target.closest('[data-v]');
      if (!target) return;
      const op = target.dataset.v;
      try {
        switch (op) {
          case 'start': {
            if (mic) {
              stopSession();
              return;
            }
            if (target.hasAttribute('aria-busy') || client.classList.contains('floating-director')) return;
            if (!origin) api.feedback?.play('lift');
            target.setAttribute('aria-busy', 'true');
            try {
              await startMic();
            } catch (error) {
              micFail(error);
            } finally {
              target.removeAttribute('aria-busy');
              origin?.removeAttribute('aria-busy');
              if (!disposed) client.classList.remove('direct-connect');
            }
            break;
          }
          case 'interrupt':
            await cut();
            activity(micReady ? 'Listening' : 'Interrupted');
            break;
          case 'reconnect':
            await cut();
            closeMic();
            replaceHistory(await read(api, endpoint, signal));
            live('talk-error', '');
            activity('Transcript synced');
            break;
          case 'brief':
            api.useBrief(draft);
            break;
          case 'revision':
            api.review(job, draft);
            break;
          case 'assign':
            api.assign(room, draft);
            break;
        }
      } catch (error) {
        err(error);
      }
    },
    { signal },
  );
  el('text-turn').addEventListener(
    'submit',
    async (e) => {
      e.preventDefault();
      const input = e.currentTarget.elements.text;
      const text = input.value;
      input.value = '';
      try {
        await turn(text);
      } catch (error) {
        if (!input.value) input.value = text;
        err(error);
      }
    },
    { signal },
  );
  el('talk-options').onsubmit = (e) => e.preventDefault();
  if (origin && !disposed) el('start-mic').click();
  window.addEventListener(
    'offline',
    () => micFail(new Error('Connection lost. Reload the transcript before continuing.')),
    { signal },
  );
}

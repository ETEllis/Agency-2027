import { test } from 'node:test';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { readFile } from 'node:fs/promises';

const root = resolve(process.env.AGENCY_ROOT || resolve(import.meta.dirname, '../..'));
const file = (path) => resolve(root, 'internal/studio/web', path);
const { bandEdge, overlapLevel, signalLevel, response, paintBand } = await import(
  pathToFileURL(file('voice-band.js'))
);
const { changeCue } = await import(pathToFileURL(file('feedback.js')));
const { flightPace } = await import(pathToFileURL(file('office.js')));

test('one turn reverses width and thickness throughout a live conversation', () => {
  for (let i = 0; i < 64; i++) {
    const phase = i * 0.617;
    for (const v of [-1, -0.75, 0, 0.75, 1]) {
      for (const z of [-0.073, 0, 0.073]) {
        const a = bandEdge(i / 9, v, i / 64, phase, z);
        const b = bandEdge(i / 9 + 2 * Math.PI, -v, i / 64, phase, -z);
        assert.ok(a.every((value, k) => Math.abs(value - b[k]) < 1e-8));
      }
    }
  }
  assert.equal(signalLevel(0), 0);
  assert.equal(signalLevel(Infinity), 0);
  assert.equal(signalLevel(1), 1);
  assert.equal(overlapLevel(0.78, 0), 0);
  assert.equal(overlapLevel(0, 0.71), 0);
  assert.ok(overlapLevel(0.72, 0.78) > 0.8);
  assert.ok(response(0, 1, 0.04) > 1 - response(1, 0, 0.04));
});

test('rounded contours are antialiased and concurrent speech warms the same surface', () => {
  const ctx = {
    canvas: { width: 324, height: 185 },
    createImageData: (w, h) => ({ data: new Uint8ClampedArray(w * h * 4) }),
    putImageData(image) {
      this.last = image.data.slice();
    },
  };
  paintBand(ctx, 324, 185, false, 0.75, 0.65, 0.5, 1, 0);
  const initial = ctx.last;
  paintBand(ctx, 324, 185, false, 0.75, 0.65, 0.5, 1, 1);
  let partial = 0,
    delta = 0;
  for (let i = 0; i < initial.length; i += 4) {
    if (initial[i + 3] > 0 && initial[i + 3] < 255) partial++;
    assert.equal(initial[i + 3], ctx.last[i + 3]);
    delta += ctx.last[i] - initial[i] - (ctx.last[i + 2] - initial[i + 2]);
  }
  assert.ok(partial > 400 && delta > 10000);
});

test('the camera eases toward real work and coasts at an approval', () => {
  assert.equal(flightPace(), 0.55);
  for (const status of ['queued', 'waiting', 'paused'])
    assert.equal(flightPace({ status, progress: 80 }), 0.24);
  const run = (progress) => flightPace({ status: 'running', progress });
  assert.ok(run(7) < run(34) && run(34) < run(97));
  assert.equal(run(-40), run(0));
  assert.equal(run(905), run(100));
  assert.equal(flightPace({ status: 'done', progress: 100 }), 0.55);
});

test('the terminal, browser and mobile clients ship the same nine mono cues', async () => {
  const unique = new Set();
  for (const key of ['select', 'switch', 'send', 'lift', 'dock', 'review', 'attention', 'step', 'complete']) {
    const name = 'agency_' + key + '.wav';
    const bytes = await readFile(file(name));
    assert.equal(bytes.toString('ascii', 0, 4), 'RIFF');
    assert.equal(bytes.readUInt16LE(22), 1);
    assert.equal(bytes.readUInt32LE(24), 44100);
    assert.equal(bytes.readUInt16LE(34), 16);
    assert.ok(bytes.length > 1500 && bytes.length < 75000);
    unique.add(bytes.toString('base64'));
    for (const target of ['clients/android/app/src/main/res/raw', 'desktop/Agency/Sources/Agency/Backdrop'])
      assert.ok(bytes.equals(await readFile(resolve(root, target, name))));
  }
  assert.equal(unique.size, 9);
});

test('cues describe transitions, never an initial or replayed snapshot', () => {
  const running = { rev: 1, jobs: [{ id: 'a', status: 'running' }], decisions: [] };
  const done = { rev: 2, jobs: [{ id: 'a', status: 'done' }], decisions: [] };
  assert.equal(changeCue(null, done), '');
  assert.equal(changeCue(done, done), '');
  assert.equal(changeCue(done, running), '');
  assert.equal(changeCue(running, done), 'complete');
  assert.equal(changeCue(running, { ...done, decisions: [{ id: 'd', status: 'pending' }] }), 'review');
  assert.equal(changeCue(running, { ...done, jobs: [{ id: 'b', status: 'done' }] }), '');
  assert.equal(changeCue(running, { ...done, jobs: [{ id: 'a', status: 'failed' }] }), 'attention');
});

const {
  effortChoices,
  accountLink,
  scannedServices,
  modelContext,
  eligible,
  preferredModel,
  verificationLink,
  onHost,
  setupKey,
  needsSetup,
} = await import(pathToFileURL(file('setup.js')));

test('setup only offers the selected model’s detected reasoning levels', () => {
  assert.deepEqual(effortChoices({ efforts: ['high', 'ultra', 'high'], defaultEffort: 'high' }), [
    ['auto', 'Automatic · High'],
    ['high', 'High'],
    ['ultra', 'Ultra'],
  ]);
  assert.deepEqual(effortChoices({ defaultEffort: 'high', efforts: [] }), [['auto', 'Automatic']]);
  assert.deepEqual(effortChoices(null), [['auto', 'Automatic']]);
  assert.deepEqual(effortChoices({ efforts: ['none', 'high'] }, 'ollama'), [
    ['auto', 'Automatic'],
    ['none', 'Off'],
    ['high', 'On'],
  ]);
  assert.equal(modelContext({ context: 131072 }, true), 4096);
  assert.equal(modelContext({ context: 1024 }, true), 1024);
  assert.equal(modelContext({ context: 131072 }, false), 131072);
  assert.equal(onHost('codex', 'http://localhost'), false);
  assert.equal(onHost('ollama', ''), true);
  assert.equal(onHost('compatible', 'https://127.0.0.2:8001/v1'), true);
  assert.equal(onHost('compatible', 'http://[::1]:8001'), true);
  assert.equal(onHost('ollama', 'https://example.org'), false);
  assert.equal(onHost('openai', ''), false);
});

test('device authorization can open only the official HTTPS origin', () => {
  const uri = 'https://auth.openai.com/codex/device';
  assert.equal(verificationLink(uri), uri);
  for (const value of [
    'http://auth.openai.com',
    'https://auth.openai.com.example.org',
    'https://auth.openai.com:444',
    'https://user@auth.openai.com',
    '/login',
    'javascript:void(0)',
  ])
    assert.equal(verificationLink(value), '');
});

test('setup dismissal is per device and host, and local policy restricts the default', () => {
  const s = {
    me: { id: 'owner', owner: true },
    node: 'office-A',
    defaultModel: 'cloud',
    localOnly: false,
    profiles: [
      { id: 'local', ready: true, local: true },
      { id: 'cloud', ready: true, local: false },
    ],
  };
  assert.equal(preferredModel(s), 'cloud');
  assert.equal(preferredModel({ ...s, localOnly: true }), 'local');
  const restricted = { ...s, me: { id: 'limited', owner: false } };
  assert.equal(preferredModel(restricted), 'local');
  assert.deepEqual(
    eligible(restricted).map((p) => p.id),
    ['local'],
  );
  assert.equal(preferredModel({ ...s, profiles: [] }), '');
  const old = Object.getOwnPropertyDescriptor(globalThis, 'localStorage');
  try {
    Object.defineProperty(globalThis, 'localStorage', {
      configurable: true,
      value: { getItem: (k) => (k === setupKey(s) ? 'later' : null) },
    });
    assert.equal(needsSetup(s), false);
    assert.equal(needsSetup(restricted), true);
    assert.equal(needsSetup({ ...s, node: 'office-B' }), true);
  } finally {
    if (old) Object.defineProperty(globalThis, 'localStorage', old);
    else delete globalThis.localStorage;
  }
});

test('automatic discovery filters host-only routes and validates provider links', () => {
  const data = {
    providers: [
      { provider: 'ollama', method: 'local' },
      { provider: 'compatible', baseURL: 'http://127.0.0.1:9001/v1' },
      { provider: 'compatible', baseURL: 'https://provider.invalid/v1' },
    ],
  };
  assert.equal(scannedServices(data).length, 3);
  assert.deepEqual(scannedServices({ ...data, onDevice: true }), [data.providers[2]]);
  assert.equal(accountLink({ loginURL: 'https://provider.invalid/keys' }), 'https://provider.invalid/keys');
  for (const url of [
    'http://provider.invalid',
    'javascript:evil()',
    'https://username@provider.invalid',
    'https://provider.invalid/#credentials',
  ])
    assert.equal(accountLink({ loginURL: url }), '');
  assert.match(setupKey({ node: 'office-a', me: { id: 'owner' } }), /^agency\.setup\.v2\./);
});

test('device speech excludes network voices and interrupts on cancellation', async () => {
  const { deviceVoices, speakOnDevice } = await import(pathToFileURL(file('device-voices.js')));
  const oldAPI = globalThis.speechSynthesis,
    oldUtterance = globalThis.SpeechSynthesisUtterance;
  let calls = 0,
    cancels = 0;
  try {
    globalThis.SpeechSynthesisUtterance = class {};
    globalThis.speechSynthesis = {
      getVoices: () => [
        { name: 'Device', lang: 'en', voiceURI: 'one', localService: true },
        { name: 'Remote', lang: 'en', voiceURI: 'two', localService: false },
      ],
      speak(message) {
        assert.ok(message.voice.localService);
        calls++;
        message.onstart?.();
      },
      cancel() {
        cancels++;
      },
    };
    const list = deviceVoices();
    assert.equal(list.length, 1);
    assert.equal(calls, 0);
    const controller = new AbortController();
    const playback = speakOnDevice(list[0].id, 'Fixture', controller.signal);
    controller.abort();
    await assert.rejects(playback, { name: 'AbortError' });
    assert.equal(calls, 1);
    assert.equal(cancels, 1);
  } finally {
    if (oldAPI) globalThis.speechSynthesis = oldAPI;
    else delete globalThis.speechSynthesis;
    if (oldUtterance) globalThis.SpeechSynthesisUtterance = oldUtterance;
    else delete globalThis.SpeechSynthesisUtterance;
  }
});

const { browserSignInLink } = await import(pathToFileURL(file('setup.js')));
const { namedProvider, suggestedVoice, starterSize, voiceCatalog } = await import(
  pathToFileURL(file('setup-choices.js'))
);

test('browser sign-in only opens the official flow with a same-host callback', () => {
  const callback = 'http://127.0.0.1:51342/auth/callback';
  const valid = new URL('https://auth.openai.com/api/accounts/authorize');
  valid.search = new URLSearchParams({
    client_id: 'dynamic_agent_client',
    response_type: 'code',
    code_challenge_method: 'S256',
    redirect_uri: callback,
    nonce: 'test',
    code_challenge: 'challenge',
    ext_agent_host_id: 'fixture',
    resource: 'https://api.openai.com/v1',
    state: 'test',
  });
  assert.equal(browserSignInLink(valid.href), valid.href);
  for (const url of [
    valid.href.replace('auth.openai.com', 'auth.openai.com.invalid'),
    valid.href.replace('auth.openai.com', 'user@auth.openai.com'),
    valid.href.replace('/authorize', '/other'),
    valid.href.replace('S256', 'plain'),
    valid.href.replace('dynamic_agent_client', 'another-client'),
    valid.href.replace('127.0.0.1', '192.0.2.11'),
    valid.href + '&redirect_uri=' + encodeURIComponent(callback),
    valid.href + '#fragment',
  ])
    assert.equal(browserSignInLink(url), '');
});

test('automatic lookup requires a known provider at its intended address', () => {
  const source = {
    id: 'refuseless',
    method: 'api',
    provider: 'compatible',
    baseURL: 'https://api.refuseless.com/v1',
  };
  assert.equal(namedProvider(source), true);
  assert.equal(namedProvider({ ...source, id: 'saved-refuseless' }), false);
  assert.equal(namedProvider({ ...source, baseURL: '' }), false);
  assert.equal(namedProvider({ ...source, baseURL: 'https://api.refuseless.com.invalid/v1' }), false);
  assert.equal(namedProvider({ ...source, provider: 'responses' }), false);
  assert.equal(namedProvider({ ...source, baseURL: 'https://user@api.refuseless.com/v1' }), false);
  assert.equal(onHost('starter', ''), true);
  assert.deepEqual(effortChoices({ efforts: ['off', 'low', 'high', 'max'], defaultEffort: 'low' }), [
    ['auto', 'Automatic · Low'],
    ['off', 'Off'],
    ['low', 'Low'],
    ['high', 'High'],
    ['max', 'Max'],
  ]);
});

test('offline defaults prefer saved voice, then the right language and regional accent', () => {
  const voices = [
    { id: 'es', language: 'es', item: { default: true } },
    { id: 'en', language: 'en-GB' },
    { id: 'en-us', language: 'en_US' },
  ];
  assert.equal(suggestedVoice(voices, '', 'en-US').id, 'en-us');
  assert.equal(suggestedVoice(voices, 'en', 'en-US').id, 'en');
  assert.equal(suggestedVoice(voices, 'gone', 'de').id, 'es');
  assert.equal(suggestedVoice([], '', 'en'), null);
  assert.match(starterSize(543000000), /543 MB/);
  assert.match(starterSize(1600000000), /1[.,]6 GB/);
  assert.equal(starterSize(0), '');
});

test('voice catalogs deduplicate pages and stop on cancellation or a repeated cursor', async () => {
  const signal = new AbortController().signal;
  const data = await voiceCatalog(
    'fish',
    async (cursor) => ({
      voices: [{ id: 'fish:a' }, { id: 'elevenlabs:other' }, ...(cursor ? [{ id: 'fish:b' }] : [])],
      models: ['v1', ...(cursor ? ['v2'] : [])],
      next: cursor ? '' : 'page-2',
    }),
    signal,
  );
  assert.deepEqual(
    data.voices.map((v) => v.id),
    ['fish:a', 'fish:b'],
  );
  assert.deepEqual(data.models, ['v1', 'v2']);
  await assert.rejects(
    voiceCatalog('fish', async () => ({ next: 'again' }), signal),
    /repeated/,
  );
  const controller = new AbortController();
  await assert.rejects(
    voiceCatalog(
      'elevenlabs',
      async () => {
        controller.abort();
        return { next: 'new' };
      },
      controller.signal,
    ),
    { name: 'AbortError' },
  );
});

const { checkRecording, fileKind, mediaKinds } = await import(pathToFileURL(file('local-media.js')));

test('only an active local multimodal model can receive the supported file types', () => {
  const profile = { id: 'starter', provider: 'starter', model: 'lfm-omni', local: true, ready: true };
  const state = { profiles: [profile], me: { owner: true } };
  assert.deepEqual(mediaKinds(state, 'starter'), ['image', 'audio']);
  assert.deepEqual(mediaKinds({ ...state, me: { owner: false } }, 'starter'), []);
  profile.model = 'qwen-light';
  assert.deepEqual(mediaKinds(state, 'starter'), ['image']);
  profile.ready = false;
  assert.deepEqual(mediaKinds(state, 'starter'), []);
  profile.ready = true;
  profile.baseURL = 'https://remote.invalid/';
  assert.deepEqual(mediaKinds(state, 'starter'), []);
  assert.equal(fileKind({ type: 'image/png', size: 5 * 1024 * 1024 }, ['image']), 'image');
  assert.throws(() => fileKind({ type: 'audio/wav', size: 100 }, ['image']), /photo/);
  assert.throws(() => fileKind({ type: 'image/png', size: 5242881 }, ['image']), /5 MiB/);
  assert.throws(() => fileKind({ type: 'image/svg+xml', size: 100 }, ['image']), /photo/);
});

test('recordings must be 16-bit PCM WAV no longer than 30 seconds', async () => {
  const source = await readFile(file('agency_select.wav'));
  const data = new Uint8Array(source).buffer;
  checkRecording(data);
  const view = new DataView(data);
  view.setUint32(24, 1, true);
  assert.throws(() => checkRecording(data), /30 seconds/);
  view.setUint32(24, 44100, true);
  view.setUint16(34, 8, true);
  assert.throws(() => checkRecording(data), /16-bit/);
  assert.throws(() => checkRecording(data.slice(0, 15)), /PCM/);
});

const { personalResult } = await import(pathToFileURL(file('office.js')));
const { repeatable, approveRepeat } = await import(pathToFileURL(file('repeat.js')));

test('completed personal work leads with the result and team work keeps the graph', () => {
  const job = { status: 'done', preset: 'director', result: 'Answer' };
  const one = { roles: [{ partners: [{}] }] };
  assert.equal(personalResult(job, one), true);
  assert.equal(personalResult({ ...job, preset: 'solo' }, one), true);
  assert.equal(personalResult({ ...job, status: 'running' }, one), false);
  assert.equal(personalResult({ ...job, preset: 'launch' }, one), false);
  assert.equal(personalResult(job, { roles: [{ partners: [{}, {}] }] }), false);
});

test('repeat permission covers every model, guest jobs cannot become ongoing work', async () => {
  const s = { me: { owner: true }, rooms: [{ id: 'desk', name: 'Desk' }], profiles: [
    { id: 'local', name: 'Local', local: true, ready: true },
    { id: 'other', name: 'Hosted reviewer', local: false, ready: true },
  ] };
  const team = { roles: [{ partners: [{ model: 'other' }] }] };
  const job = { status: 'done', revision: 1, room: 'desk' };
  assert.equal(repeatable(s, job), true);
  for (const extra of [{ guestOnly: true }, { transferTo: 'other' }, { source: 'schedule/self' }])
    assert.equal(repeatable(s, { ...job, ...extra }), false);
  let prompt;
  const api = { current: () => s, confirmAction: async (...args) => { prompt = args; return false; } };
  const schedule = { trigger: 'inbound', room: 'desk', model: 'local' };
  assert.equal(await approveRepeat(api, schedule, team, true), false);
  assert.match(prompt[1], /Hosted reviewer/);
  assert.match(prompt[1], /charges/);
  s.localOnly = true;
  await assert.rejects(approveRepeat(api, schedule, team, true), /online model/);
});

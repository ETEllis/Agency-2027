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

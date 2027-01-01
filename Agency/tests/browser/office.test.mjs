// Exercise the compiled host and its embedded application, with no personal
// profiles or network access beyond a disposable loopback test listener.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { resolve, join } from 'node:path';
import { chromium } from 'playwright';

const local = createRequire(import.meta.url);
const root = resolve(process.env.AGENCY_ROOT || join(import.meta.dirname, '../..'));
const binary = resolve(process.env.AGENCY_BIN || join(root, 'agency'));
async function boot(home) {
  const env = {};
  for (const name of [
    'PATH',
    'HOME',
    'TMPDIR',
    'TEMP',
    'TMP',
    'GOCACHE',
    'GOTMPDIR',
    'GOPATH',
    'GOROOT',
    'SystemRoot',
    'USERPROFILE',
    'LOCALAPPDATA',
  ]) {
    if (process.env[name]) env[name] = process.env[name];
  }
  env.AGENCY_LOCAL_MODEL = 'offline-fixture';
  env.GOMAXPROCS = '2';
  env.GOTELEMETRY = 'off';
  const proc = spawn(
    binary,
    ['studio', '--home', home, 'serve', '--listen', '127.0.0.1:0', '--site', join(root, 'launch/site')],
    { env, stdio: ['ignore', 'pipe', 'pipe'] },
  );
  let status = '';
  proc.stderr.on('data', (chunk) => {
    status += chunk.toString().slice(0, 450);
  });
  const started = new Promise((resolve, reject) => {
    let data = '';
    proc.once('error', reject);
    proc.once('exit', (code) => reject(new Error('Local office ended with ' + code + ' ' + status)));
    proc.stdout.on('data', (chunk) => {
      data += chunk;
      const match = data.match(/http:\/\/127\.0\.0\.1:\d+(?=\s)/);
      if (match) resolve(match[0]);
    });
  });
  return { proc, started };
}

test(
  'launch credits, team switch, interrupted client and checkout recovery',
  { timeout: 150000 },
  async (t) => {
    const home = await mkdtemp(join(tmpdir(), 'agency-web-'));
    const { proc, started } = await boot(home);
    t.after(async () => {
      if (proc.pid && proc.exitCode === null && proc.signalCode === null) {
        const stopped = once(proc, 'exit');
        proc.kill('SIGTERM');
        await stopped;
      }
      await rm(home, { recursive: true, force: true });
    });
    const origin = await started;
    const browser = await chromium.launch({
      headless: true,
      executablePath: process.env.AGENCY_TEST_BROWSER || undefined,
    });
    t.after(() => browser.close());
    const context = await browser.newContext({
      reducedMotion: 'reduce',
      viewport: { width: 1440, height: 928 },
      colorScheme: 'light',
    });
    const page = await context.newPage();
    const errors = [];
    page.on('pageerror', (error) => errors.push(error.message));
    page.setDefaultTimeout(12000);
    await page.route('**/*', (route) =>
      new URL(route.request().url()).origin === origin ? route.continue() : route.abort(),
    );
    const auth = await context.request.post(origin + '/api/session', {
      data: { token: (await readFile(join(home, 'owner.token'), 'utf8')).trim() },
    });
    assert.equal(auth.status(), 200);
    const state = async () => {
      const r = await context.request.get(origin + '/api/state');
      assert.equal(r.status(), 200);
      return r.json();
    };
    const checkA11y = async () => {
      if (!(await page.evaluate(() => !!window.axe))) {
        await page.evaluate(await readFile(local.resolve('axe-core/axe.min.js'), 'utf8'));
      }
      const issues = await page.evaluate(async () => {
        const v = await window.axe.run(document, {
          runOnly: { type: 'tag', values: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'] },
        });
        return v.violations.map((r) => [r.id, r.nodes.map((n) => n.target)]);
      });
      assert.deepEqual(issues, []);
    };
    await page.goto(origin + '/launch/');
    assert.equal(await page.locator('#roles button').count(), 6);
    await page.waitForSelector('.port canvas');
    await page.selectOption('select[name=appearance]', 'dark');
    assert.equal(await page.locator('html').getAttribute('data-theme'), 'dark');
    await page.selectOption('select[name=appearance]', 'system');
    assert.equal(await page.locator('html').getAttribute('data-theme'), 'light');
    // The card moves from its surface. An identical drag in the editor selects text.
    const notebook = page.locator('.notebook');
    await notebook.scrollIntoViewIfNeeded();
    await page.evaluate(() => document.fonts.ready);
    const homeBox = await notebook.boundingBox();
    const dragFrom = async (target) => {
      const { x, y } = await target.boundingBox();
      await page.mouse.move(x + 12, y + 12);
      await page.mouse.down();
      await page.mouse.move(x + 108, y + 12, { steps: 4 });
      await page.mouse.up();
    };
    await dragFrom(notebook);
    assert.equal((await notebook.boundingBox()).x, homeBox.x + 96);
    const editor = page.locator('#notes');
    await dragFrom(editor);
    assert.ok(await editor.evaluate((el) => el.selectionEnd > el.selectionStart));
    await editor.press('ArrowLeft');
    assert.equal((await notebook.boundingBox()).x, homeBox.x + 96);
    await notebook.press('ArrowLeft');
    assert.equal((await notebook.boundingBox()).x, homeBox.x + 64);
    await page.locator('#notes-title').dblclick();
    assert.equal((await notebook.boundingBox()).x, homeBox.x);

    // Source-only checkouts have a real build path when no archive is staged.
    if (!(await context.request.get(origin + '/launch/downloads/SHA256SUMS')).ok()) {
      assert.equal(await page.locator('a[data-source]').isVisible(), true);
      assert.equal(await page.locator('a[data-package]').isVisible(), false);
    }
    await page.locator('#roles button').last().click();
    await page.locator('#jump').click();
    assert.equal(await page.locator('#event').textContent(), 'File saved');
    await page.locator('.use').first().click();
    await page.waitForSelector('.composer');
    await page.locator('#sheet.studio-setup [data-setup=later]').click();
    await page.waitForSelector('#sheet:not([open])', { state: 'attached' });
    const ui = await state();
    assert.deepEqual(
      ui.presets.find((x) => x.id === 'launch'),
      (await (await context.request.get(origin + '/launch/replay.json')).json()).team,
    );
    assert.equal(ui.jobs.length, 0);
    assert.equal(ui.presets.length, 12);
    assert.equal(await page.locator('#brief').inputValue(), '');
    assert.match(await page.locator('.team-choice').innerText(), /Launch agency/);
    await page.waitForSelector('.port canvas');
    assert.equal(await page.locator('.port').isDisabled(), true);
    await checkA11y();
    const draft = 'What happens when two promotions apply?';
    await page.locator('#brief').fill(draft);
    await page.emulateMedia({ colorScheme: 'dark' });
    await page.waitForSelector('html[data-theme=dark]');
    await page.locator('.base-tools [data-action=appearance]').click();
    await page.locator('input[name=appearance][value=light]').check();
    await page.waitForSelector('html[data-theme=light]');
    await page.locator('[data-feedback=sound]').uncheck();
    await page.keyboard.press('Escape');
    assert.equal(await page.locator('#brief').inputValue(), draft);
    await page.emulateMedia({ colorScheme: 'light' });
    // The capture stream is a local, silent Web Audio source. No actual
    // microphone, model or voice provider is involved in this lifecycle test.
    await page.route('**/api/voice/settings', async (route) => {
      const result = await context.request.get(origin + '/api/voice/settings');
      const prefs = await result.json();
      const local = prefs.providers.find((p) => p.id === 'local');
      Object.assign(local, { ready: true, streaming: false, stt: true });
      prefs.stt = 'local';
      await route.fulfill({ json: prefs });
    });
    await page.evaluate(() => {
      Object.defineProperty(navigator.mediaDevices, 'getUserMedia', {
        value: async () => {
          const ctx = new AudioContext();
          const output = ctx.createMediaStreamDestination();
          window.testMic = output.stream.getAudioTracks()[0];
          window.testAudioContext = ctx;
          return output.stream;
        },
      });
    });
    await page.locator('.talk-key').click();
    await page.waitForSelector('#sheet.floating-director .voice-cradle');
    assert.equal(await page.locator('#sheet .sheet-head').isVisible(), false);
    assert.equal(await page.locator('#sheet').evaluate((el) => el.matches(':modal')), false);
    await page.locator('#brief').focus();
    await page.keyboard.press('Escape');
    await page.waitForFunction(() => window.testMic.readyState === 'ended');
    await page.waitForSelector('#sheet:not(.floating-director) #start-mic');
    await page.evaluate(() => window.testAudioContext.close());
    await page.keyboard.press('Escape');
    await page.waitForSelector('#voice-band', { state: 'detached' });
    await page.unroute('**/api/voice/settings');
    assert.equal(await page.locator('#brief').inputValue(), draft);
    assert.equal((await state()).jobs.length, 0);
    await page.locator('.station-key[data-id="pair"]').click();
    await page.locator('[data-action=attach]').waitFor();
    assert.equal(await page.locator('#brief').inputValue(), draft);
    await page.locator('[data-action=example]').click();
    await page.locator('.fixture-label').waitFor();
    await page.locator('#go').click();
    await page.waitForSelector('.together-view .node');
    await context.setOffline(true);
    await page.setViewportSize({ width: 390, height: 844 });
    await context.setOffline(false);
    await page.reload();
    await page.waitForSelector('.team-view .node');
    await page.waitForFunction(
      () => document.querySelector('.outcome .status')?.textContent.includes('Complete'),
      undefined,
      { timeout: 90000 },
    );
    const complete = await state();
    assert.equal(complete.jobs.length, 1);
    const job = complete.jobs[0];
    assert.equal(job.status, 'done');
    assert.equal(job.preset, 'checkout');
    assert.equal(await page.locator('.node').count(), 10);
    assert.equal(await page.locator('.edges>line').count(), 22);
    const events = complete.events.filter((e) => e.job === job.id);
    const fail = events.findIndex((e) => e.kind === 'failed');
    assert.ok(fail > 0);
    assert.deepEqual([events[fail - 1].progress, events[fail].progress], [34, 27]);
    await page.setViewportSize({ width: 1440, height: 928 });
    await page.waitForSelector('.together-view .threads');
    const slider = page.locator('[name=scrub]');
    await slider.focus();
    await slider.press('Home');
    for (let n = 0; n < fail; n++) await slider.press('ArrowRight');
    assert.equal(await page.locator('.event-focus').getAttribute('data-id'), events[fail].id);
    assert.match(await page.locator('#reviewing').innerText(), /27%/);
    await page.locator('#topbar [data-action=theme]').click();
    assert.equal(await page.locator('html').getAttribute('data-theme'), 'dark');
    assert.equal(await slider.inputValue(), String(fail));
    assert.equal(await page.locator('.voice-cradle').count(), 0);
    await page.locator('.event-focus [data-action=artifact]').click();
    await page.locator('#sheet .document').waitFor();
    assert.match(await page.locator('#sheet').innerText(), /Verified SHA-256/);
    await page.keyboard.press('Escape');
    await page.locator('.show-time').click();
    await page.waitForSelector('.time-view .threads');
    assert.equal(await slider.inputValue(), String(fail));
    await checkA11y();
    await page.locator('.show-output').click();
    await page.waitForSelector('.filelist');
    assert.match(await page.locator('.filelist').innerText(), /checkout\.zip/);
    assert.deepEqual(errors, []);
    await setupFlow(browser, origin, ui);
  },
);

// The account and voice services below are route fixtures. They never talk
// to a provider. The client code and document come from the compiled host.
async function setupFlow(browser, origin, initial) {
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 },
    colorScheme: 'dark',
    reducedMotion: 'reduce',
  });
  try {
    const page = await context.newPage();
    const actions = [];
    const failures = [];
    page.on('pageerror', (e) => failures.push(e.name));
    page.setDefaultTimeout(5500);
    let state = {
      ...initial,
      profiles: [
        { id: 'local', provider: 'ollama', name: 'Local', model: 'fixture', ready: true, local: true },
      ],
      defaultModel: 'local',
      localOnly: true,
    };
    let me = { id: 'owner', owner: true };
    let account = { available: true, signedIn: false, method: 'none', state: 'idle' };
    let configured = false;
    let prefs = {
      fast: 'local',
      deep: '',
      stt: 'local',
      voice: 'local:default',
      favorites: [],
      assignments: {},
      options: { local: { model: 'system' } },
      providers: [
        { id: 'local', name: 'Host', ready: true, stt: true, tts: true, models: ['system'] },
        {
          id: 'openai',
          name: 'OpenAI',
          ready: false,
          configured: false,
          tts: true,
          stt: true,
          models: ['test-voice'],
        },
      ],
    };
    const profile = {
      id: 'preview-model',
      name: 'Example',
      efforts: ['medium', 'ultra'],
      defaultEffort: 'medium',
      context: 100000,
      source: 'provider',
    };
    await page.route('**/*', async (route) => {
      const request = route.request();
      const u = new URL(request.url());
      if (u.origin !== origin) return route.abort();
      if (!u.pathname.startsWith('/api/')) return route.continue();
      const path = u.pathname.slice(5);
      const data = request.postDataJSON() || {};
      const reply = (json) => route.fulfill({ json });
      switch (path) {
        case 'me':
          return reply(me);
        case 'exchange':
          return reply({ node: 'onboarding-fixture' });
        case 'conflicts':
          return reply({});
        case 'events':
          return route.fulfill({ status: 204 });
        case 'state':
          return reply(state);
        case 'setup':
          actions.push('status');
          return reply({
            codex: account,
            configured,
            defaultModel: state.defaultModel,
            localOnly: state.localOnly,
          });
        case 'setup/scan':
          actions.push('scan');
          return reply({
            providers: [
              {
                id: 'local',
                name: 'Ollama',
                provider: 'ollama',
                baseURL: 'http://127.0.0.1:11434',
                method: 'local',
                configured: true,
                profileID: 'local',
                models: [
                  {
                    id: 'fixture',
                    name: 'Fixture',
                    efforts: ['none', 'high'],
                    context: 128000,
                    source: 'model',
                  },
                ],
              },
              {
                id: 'custom',
                name: 'Example API',
                provider: 'compatible',
                baseURL: 'https://provider.invalid/v1',
                method: 'api',
                configured: false,
                models: [],
                loginURL: 'https://provider.invalid/account',
              },
            ],
            voices: [
              {
                id: 'local',
                name: 'Host',
                configured: true,
                ready: true,
                models: ['system'],
                source: 'device',
                voices: [
                  { id: 'local:default', name: 'Host voice' },
                  { id: 'local:blue', name: 'Blue' },
                ],
              },
              {
                id: 'openai',
                name: 'OpenAI',
                configured: false,
                ready: false,
                models: ['test-voice'],
                source: 'library',
                voices: [{ id: 'openai:example', name: 'Sample' }],
              },
            ],
            localOnly: state.localOnly,
          });
        case 'setup/login':
          actions.push(data.action);
          account =
            data.action === 'start'
              ? {
                  available: true,
                  signedIn: false,
                  state: 'pending',
                  userCode: 'test only',
                  verificationUri: 'https://auth.openai.com/codex/device',
                }
              : { available: true, signedIn: false, state: 'idle', method: 'none' };
          return reply({ codex: account });
        case 'setup/catalog':
          actions.push('catalog');
          if (state.localOnly && data.provider === 'codex')
            failures.push('hosted discovery without permission');
          return reply({ provider: data.provider, models: [profile] });
        case 'setup/invite':
          actions.push('invite');
          return reply({
            link: 'agency://connect#fixture',
            expires: new Date(Date.now() + 300000).toISOString(),
          });
        case 'action':
          actions.push(data.action);
          state.rev++;
          if (data.action === 'localOnly') state.localOnly = data.enabled;
          if (data.action === 'profile') {
            state.profiles.push({ ...data.profile, ready: false, local: false });
            return reply({ id: data.profile.id });
          }
          if (data.action === 'test') {
            const saved = state.profiles.find((p) => p.id === data.model);
            saved.ready = true;
            saved.effectiveEffort = saved.effort;
          }
          if (data.action === 'defaultModel') {
            state.defaultModel = data.model;
            configured = true;
          }
          return reply({ id: data.model || 'owner' });
        case 'voice/settings':
          if (request.method() === 'POST') {
            actions.push('voice');
            prefs = { ...prefs, ...data };
          }
          return reply({ ...prefs, localOnly: state.localOnly });
        case 'voice/voices':
          return reply({
            voices: [
              { id: 'local:default', name: 'Host voice' },
              { id: 'local:blue', name: 'Blue' },
            ],
          });
        default:
          return route.fulfill({ status: 404, json: { error: 'Unexpected fixture endpoint.' } });
      }
    });
    const setup = (name) => page.locator('#sheet [data-setup="' + name + '"]');
    const entry = page.locator('[data-action=setup]');
    const confirm = page.locator('#ask button[value=yes]');
    const cancel = page.locator('#ask button[value=cancel]');
    await page.goto(origin + '/?team=launch');
    await setup('chatgpt').waitFor();
    const found = page.locator('[name=setup-found]');
    await found.waitFor();
    assert.deepEqual(actions, ['status', 'scan']);
    assert.equal(await found.locator('option').count(), 3);
    await found.selectOption('0.0');
    assert.deepEqual(
      await page
        .locator('[name=setup-effort] option')
        .evaluateAll((items) => items.map((el) => el.textContent)),
      ['Automatic', 'Off', 'On'],
    );
    assert.equal(await page.locator('.setup-advanced').evaluate((el) => el.open), false);
    await found.selectOption('1');
    assert.equal(await page.locator('.setup-account').count(), 1);
    assert.deepEqual(actions, ['status', 'scan']);
    assert.equal(await page.locator('#sheet').evaluate((el) => el.scrollWidth <= el.clientWidth), true);
    await setup('chatgpt').click();
    await page.locator('#setup-login a').waitFor();
    assert.deepEqual(actions, ['status', 'scan', 'start']);
    await setup('cancel-login').click();
    await setup('chatgpt').waitFor();
    assert.equal(await page.locator('#setup-login code').count(), 0);
    assert(!actions.includes('catalog'));
    await setup('later').click();
    await page.reload();
    await page.waitForSelector('.composer');
    assert.equal(await setup('later').count(), 0);
    account = { available: true, signedIn: true, method: 'chatgpt', state: 'signedIn' };
    await page.goto(origin + '/#settings=models');
    await entry.click();
    await setup('chatgpt').click();
    await cancel.click();
    assert.equal(state.localOnly, true);
    assert(!actions.includes('catalog'));
    await setup('chatgpt').click();
    await confirm.click();
    const effort = page.locator('[name=setup-effort]');
    await effort.waitFor();
    assert.deepEqual(await effort.locator('option').evaluateAll((els) => els.map((e) => e.value)), [
      'auto',
      'medium',
      'ultra',
    ]);
    assert.deepEqual(actions.slice(-2), ['localOnly', 'catalog']);
    await effort.selectOption('ultra');
    await setup('test').click();
    await cancel.click();
    assert(!actions.includes('profile'));
    await setup('test').click();
    await confirm.click();
    await setup('default').waitFor();
    assert.deepEqual(actions.slice(-2), ['profile', 'test']);
    assert.equal(state.profiles.at(-1).effort, 'ultra');
    assert.equal(state.profiles.at(-1).context, 100000);
    await setup('default').click();
    await page.locator('[name=setup-voice]').selectOption('openai:example');
    await page.locator('[name=voice-token]').waitFor();
    assert.equal(await setup('preview').count(), 0);
    await page.locator('[name=setup-voice]').selectOption('local:blue');
    await setup('finish').click();
    await setup('done').waitFor();
    assert.equal(state.defaultModel, state.profiles.at(-1).id);
    assert.equal(prefs.fast, state.defaultModel);
    assert.equal(prefs.voice, 'local:blue');
    await setup('link').click();
    await page.locator('.setup-invite form button[type=submit]').click();
    await page.locator('[name=agency-link]').waitFor();
    await page.keyboard.press('Escape');
    await page.waitForSelector('[name=agency-link]', { state: 'detached' });
    assert.equal(
      await page.evaluate(() =>
        Object.values(localStorage).some(
          (v) => v.includes('agency://connect') || v.includes('auth.openai.com') || v.includes('test only'),
        ),
      ),
      false,
    );
    await page.evaluate(() => localStorage.clear());
    await page.goto(origin + '/?team=launch');
    await page.waitForSelector('.composer');
    assert.equal(await page.locator('.model-choice select').inputValue(), state.defaultModel);
    assert.match(await page.locator('.team-choice').innerText(), /Launch agency/);
    assert.equal(await setup('later').count(), 0);
    me = { id: 'viewer', owner: false, rooms: ['desk'] };
    const before = actions.length;
    await page.reload();
    await page.waitForSelector('.composer');
    assert.equal(await page.locator('.model-choice select').inputValue(), 'local');
    await page.goto(origin + '/#settings=devices');
    await entry.click();
    await setup('voices').waitFor();
    assert.equal(await setup('chatgpt').count(), 0);
    assert.equal(await page.locator('[data-action=inviteDevice]').count(), 0);
    assert.equal(actions.length, before);
    assert.deepEqual(failures, []);
  } finally {
    await context.close();
  }
}

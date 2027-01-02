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
  env.HOME = home;
  env.CODEX_HOME = join(home, 'codex');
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

async function fixture(t) {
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
  return { browser, origin, home };
}

test(
  'launch credits, team switch, interrupted client and checkout recovery',
  { timeout: 150000 },
  async (t) => {
    const { browser, origin, home } = await fixture(t);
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
      assert.equal(await page.locator('[data-source]').isVisible(), true);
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
    // Exercise the real schedule API only in this disposable office. Automatic
    // execution is declined. The edited recurrence is explicitly saved paused.
    await page.locator('[data-action=repeat]').click();
    const ongoing = page.locator('#sheet [data-form=repeat]');
    await ongoing.waitFor();
    assert.equal(await ongoing.locator('[name=brief]').inputValue(), job.brief);
    assert.equal(await ongoing.locator('[name=frequency]').inputValue(), 'manual');
    await ongoing.locator('[name=frequency]').selectOption('message');
    await ongoing.locator('button[type=submit]').click();
    await page.locator('#ask [value=cancel]').click();
    assert.equal((await state()).schedules.length, 0);
    await ongoing.locator('[name=frequency]').selectOption('manual');
    if (process.env.AGENCY_TEST_SCREENSHOTS)
      await page.screenshot({ path: join(process.env.AGENCY_TEST_SCREENSHOTS, 'ongoing.png') });
    await ongoing.locator('button[type=submit]').click();
    await page.waitForSelector('.schedule-row');
    let linked = (await state()).schedules[0];
    assert.equal(linked.sourceJob, job.id);
    assert.equal(linked.sourceVersion, job.revision);
    assert.equal(linked.room, job.room);
    assert.equal(linked.preset, job.preset);
    assert.equal(linked.model, job.model);
    assert.equal(linked.budget, job.budget);
    assert.equal(linked.trigger, 'manual');
    await page.locator('.schedule-row [data-action=schedule]').click();
    await ongoing.locator('[name=brief]').fill('Check the discounts again with the original rules.');
    await ongoing.locator('[name=frequency]').selectOption('weekly');
    await ongoing.locator('[name=paused]').check();
    await ongoing.locator('button[type=submit]').click();
    await page.locator('.schedule-row .status.paused').waitFor();
    linked = (await state()).schedules[0];
    assert.equal(linked.interval, 604800);
    assert.equal(linked.paused, true);
    assert.equal(linked.sourceJob, job.id);
    assert.equal(linked.brief, 'Check the discounts again with the original rules.');
    await page.locator('.schedule-row [data-action=toggleSchedule]').click();
    await page.locator('#ask [value=cancel]').click();
    assert.equal((await state()).schedules[0].paused, true);
    assert.equal((await state()).jobs.length, 1);
    await page.locator('.repeat-links a').first().click();
    await page.waitForSelector('.filelist');
    assert.match(await page.locator('.filelist').innerText(), /checkout\.zip/);
    // The embedded hosting guide returns a script for review. No provider
    // console is opened and no script, account or network listener is started.
    await page.goto(origin + '/#settings=hosting');
    await page.locator('[data-host=network]').click();
    await page.locator('[data-host=recheck]').waitFor();
    await page.locator('[data-host=always]').click();
    await page.locator('[name=hosting]').selectOption('vps');
    await page.locator('[data-host=prepare]').click();
    const script = page.locator('[name=setup-script]');
    await script.waitFor({ state: 'attached' });
    assert.match(await script.inputValue(), /agency-studio/);
    assert.equal((await state()).jobs.length, 1);
    await page.locator('[data-action=setup]').click();
    await page.locator('[data-setup=contacts]').click();
    await page.locator('[name=contact-mode]').selectOption('account');
    for (const type of ['sms', 'call']) {
      await page.locator('[name=contact-channel]').selectOption(type);
      assert.equal(await page.locator('[name=twilioSid]').isVisible(), true);
      assert.equal(await page.locator('[name=twilio]').getAttribute('type'), 'password');
    }
    await page.locator('[name=contact-channel]').selectOption('email');
    assert.equal(await page.locator('[name=resend]').isVisible(), true);
    await page.locator('[name=contact-mode]').selectOption('sandbox');
    if (process.env.AGENCY_TEST_SCREENSHOTS)
      await page.screenshot({ path: join(process.env.AGENCY_TEST_SCREENSHOTS, 'contacts.png') });
    await page.locator('.setup-contact-form button[type=submit]').click();
    await page.getByRole('link', { name: 'Open Contact Desk' }).click();
    await page.locator('.contact-row').waitFor();
    const sandbox = await (await context.request.get(origin + '/api/contact/state')).json();
    assert.equal(sandbox.live, false);
    assert.equal(sandbox.grants.length, 0);
    assert.equal(sandbox.messages.length, 1);
    assert.equal(sandbox.messages[0].sandbox, true);
    assert.equal(sandbox.messages[0].direction, 'inbound');
    await page.locator('.contact-row').click();
    assert.equal(await page.locator('[data-contact=suggest]').count(), 0);
    await page.keyboard.press('Escape');
    assert.equal((await state()).jobs.length, 1);
    assert.deepEqual(errors, []);
  },
);

test(
  'first visit with local discovery, sign-in, starter download and hosted choices',
  { timeout: 90000 },
  async (t) => {
    const { browser, origin, home } = await fixture(t);
    const session = await browser.newContext();
    const auth = await session.request.post(origin + '/api/session', {
      data: { token: (await readFile(join(home, 'owner.token'), 'utf8')).trim() },
    });
    assert.equal(auth.status(), 200);
    const initial = await (await session.request.get(origin + '/api/state')).json();
    await session.close();
    await setupFlow(browser, origin, initial);
    await firstVisit(browser, origin, initial);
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
      defaultModel: '',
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
          if (data.network !== 'vpn') failures.push('VPN-only invitation was not requested');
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
    await found.waitFor({ state: 'attached' });
    assert.equal(await page.locator('.setup-advanced').evaluate((el) => el.open), false);
    assert.equal(await setup('quick').isVisible(), true);
    await page.locator('.setup-advanced > summary').click();
    assert.deepEqual([...actions].sort(), ['scan', 'status']);
    assert.equal(await found.locator('option').count(), 3);
    await found.selectOption('0.0');
    assert.deepEqual(
      await page
        .locator('[name=setup-effort] option')
        .evaluateAll((items) => items.map((el) => el.textContent)),
      ['Automatic', 'Off', 'On'],
    );
    await found.selectOption('1');
    assert.equal(await page.locator('.setup-account').count(), 1);
    assert.deepEqual([...actions].sort(), ['scan', 'status']);
    assert.equal(await page.locator('#sheet').evaluate((el) => el.scrollWidth <= el.clientWidth), true);
    await setup('chatgpt').click();
    await setup('allow').click();
    await page.locator('#setup-login a').waitFor();
    assert.deepEqual([...actions].sort(), ['localOnly', 'scan', 'start', 'status']);
    await setup('cancel-login').click();
    await setup('chatgpt').waitFor();
    assert.equal(await page.locator('#setup-login code').count(), 0);
    assert(!actions.includes('catalog'));
    await setup('later').click();
    state.localOnly = true;
    await page.reload();
    await page.waitForSelector('.composer');
    assert.equal(await setup('later').count(), 0);
    account = { available: true, signedIn: true, method: 'chatgpt', state: 'signedIn' };
    await page.goto(origin + '/#settings=models');
    await entry.click();
    await setup('chatgpt').click();
    await setup('allow').waitFor();
    await setup('back').click();
    assert.equal(state.localOnly, true);
    assert(!actions.includes('catalog'));
    await setup('chatgpt').click();
    await setup('allow').click();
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
    await page.locator('.setup-invite summary').click();
    await page.locator('[name=device-network]').selectOption('vpn');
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

async function firstVisit(browser, origin, initial) {
  const context = await browser.newContext({
    viewport: { width: 390, height: 844 },
    colorScheme: 'light',
    locale: 'en-US',
    reducedMotion: 'reduce',
  });
  try {
    const page = await context.newPage();
    const failures = [];
    const calls = [];
    page.on('pageerror', (e) => failures.push(e.message));
    page.setDefaultTimeout(6000);
    await page.addInitScript(() => {
      const engine = new EventTarget();
      engine.getVoices = () => [
        { name: 'Cloud', lang: 'en-US', voiceURI: 'remote', localService: false, default: true },
        { name: 'Daniel', lang: 'en-GB', voiceURI: 'british', localService: true },
        { name: 'Ava', lang: 'en-US', voiceURI: 'local', localService: true },
      ];
      Object.defineProperty(window, 'speechSynthesis', { value: engine });
      Object.defineProperty(window, 'SpeechSynthesisUtterance', { value: class {} });
      window.open = (url) => {
        window.opened = url;
        return null;
      };
    });
    const state = { ...initial, profiles: [], localOnly: true, defaultModel: '', devices: [] };
    const choices = [
      { id: 'mini', name: 'Qwen Mini', bytes: 516000000, state: 'available', profileID: 'starter' },
      { id: 'larger', name: 'Qwen Large', bytes: 1200000000, state: 'available', profileID: 'starter' },
    ];
    let starter = { ...choices[0], received: 0, choices };
    let attempt = 0;
    let scans = [];
    let slowModel, slowVoice;
    const pendingModel = Promise.withResolvers();
    const pendingVoice = Promise.withResolvers();
    const services = [
      {
        id: 'refuseless',
        name: 'Refuseless',
        provider: 'compatible',
        baseURL: 'https://api.refuseless.com/v1',
        method: 'api',
        configured: false,
        models: [],
        loginURL: 'https://refuseless.com/',
      },
      {
        id: 'responses',
        name: 'OpenAI API',
        provider: 'responses',
        baseURL: 'https://api.openai.com/v1',
        method: 'api',
        configured: false,
        models: [],
      },
      {
        id: 'saved-custom',
        name: 'Custom address',
        provider: 'compatible',
        baseURL: 'https://provider.invalid/v1',
        method: 'api',
        configured: false,
        models: [],
      },
    ];
    const offline = {
      id: 'local',
      name: 'System',
      ready: true,
      configured: true,
      stt: true,
      tts: true,
      voices: [{ id: 'local:default', name: 'System voice' }],
      models: ['system'],
    };
    const voices = [
      offline,
      ...['elevenlabs', 'fish'].map((id) => ({
        id,
        name: id === 'fish' ? 'Fish Audio' : 'ElevenLabs',
        ready: false,
        configured: false,
        stt: true,
        tts: true,
        models: ['fallback'],
        voices: [],
      })),
    ];
    const prefs = { fast: 'local', stt: 'local', voice: 'local:default', providers: voices, options: {} };
    const catalog = JSON.parse(await readFile(join(root, 'internal/studio/hosting.json'), 'utf8'));
    const auth = new URL('https://auth.openai.com/api/accounts/authorize');
    auth.search = new URLSearchParams({
      client_id: 'dynamic_agent_client',
      response_type: 'code',
      code_challenge_method: 'S256',
      nonce: 'test',
      code_challenge: 'challenge',
      ext_agent_host_id: 'fixture',
      resource: 'https://api.openai.com/v1',
      redirect_uri: 'http://127.0.0.1:50123/auth/callback',
      state: 'test-only',
    });
    const signedOut = { browser: true, available: true, state: 'idle', signedIn: false, method: 'none' };
    let account = signedOut;
    const capture = async (name) => {
      if (process.env.AGENCY_TEST_SCREENSHOTS)
        await page.screenshot({ path: join(process.env.AGENCY_TEST_SCREENSHOTS, name + '.png') });
    };
    await page.route('**/*', async (route) => {
      const req = route.request();
      const u = new URL(req.url());
      if (u.origin !== origin) return route.abort();
      if (!u.pathname.startsWith('/api/')) return route.continue();
      const path = u.pathname.slice(5);
      const data = req.postDataJSON() || {};
      const reply = (json) => route.fulfill({ json });
      calls.push({ path, data, method: req.method() });
      if (/abl_|voice-key/.test(req.url())) failures.push('key in URL');
      switch (path) {
        case 'me':
          return reply({ id: 'owner', owner: true, name: 'Owner' });
        case 'exchange':
          return reply({ node: 'first-visit' });
        case 'conflicts':
          return reply({});
        case 'events':
          return route.fulfill({ status: 204 });
        case 'state':
          return reply(state);
        case 'setup':
          return reply({ codex: account, localOnly: state.localOnly });
        case 'setup/scan':
          return reply({ providers: [...scans, ...services], voices, starter, localOnly: state.localOnly });
        case 'setup/login':
          account =
            data.action === 'start'
              ? { ...signedOut, state: 'pending', verificationUri: auth.href }
              : signedOut;
          return reply({ codex: account });
        case 'setup/starter':
          if (req.method() === 'POST') {
            const chosen = choices.find((item) => item.id === data.id);
            if (!chosen) failures.push('unexpected starter id');
            starter = { ...chosen, choices, state: ++attempt === 1 ? 'failed' : 'installing', received: 0 };
          } else if (starter.state === 'installing') {
            if (!starter.received) starter.received = starter.bytes / 2;
            else {
              starter.state = 'ready';
              choices[1].state = 'ready';
              state.profiles = [
                {
                  id: 'starter',
                  provider: 'starter',
                  name: starter.name,
                  model: starter.id,
                  baseURL: '',
                  ready: true,
                  local: true,
                },
              ];
              state.defaultModel = 'starter';
              state.rev++;
              prefs.fast = 'starter';
            }
          }
          return reply(starter);
        case 'setup/catalog':
          if (state.localOnly) failures.push('catalog without permission');
          if (data.key === 'abl_wait')
            await new Promise((resolve) => {
              slowModel = resolve;
              pendingModel.resolve();
            });
          return reply({
            provider: data.provider,
            models: [
              {
                id: data.key === 'abl_wait' ? 'stale' : 'smart',
                name: 'Smart',
                source: 'provider',
                efforts: ['off', 'low', 'high', 'max'],
                defaultEffort: 'low',
              },
              {
                id: 'simple',
                name: 'Simple',
                source: 'provider',
                efforts: ['off', 'high'],
                defaultEffort: 'off',
              },
            ],
          });
        case 'action':
          if (data.action === 'localOnly') state.localOnly = data.enabled;
          else if (data.action === 'defaultModel') state.defaultModel = data.model;
          else if (data.action === 'test') state.profiles.find((item) => item.id === data.model).ready = true;
          else if (data.action === 'profile') {
            state.profiles.push({ ...data.profile, local: data.profile.provider === 'ollama', ready: false });
          } else if (data.action === 'revoke') state.devices.find((d) => d.id === data.id).revoked = true;
          else failures.push(data.action);
          state.rev++;
          return reply({ id: data.profile?.id || data.model || 'owner' });
        case 'voice/settings':
          if (req.method() === 'POST') Object.assign(prefs, data);
          return reply({ ...prefs, localOnly: state.localOnly });
        case 'voice/catalog': {
          if (state.localOnly) failures.push('voice catalog without permission');
          const provider = data.provider;
          if (data.key === 'voice-key-slow')
            await new Promise((resolve) => {
              slowVoice = resolve;
              pendingVoice.resolve();
            });
          if (data.key === 'voice-key-old') return route.fulfill({ status: 404, json: {} });
          const id = provider + ':' + (data.cursor ? 'last' : 'first');
          return reply({
            voices: [{ id, name: data.key === 'voice-key-slow' ? 'Stale' : id }],
            models: provider === 'fish' ? ['fish-1', 'fish-2'] : ['eleven-3', 'eleven-4'],
            next: data.cursor ? '' : 'second',
          });
        }
        case 'voice/key':
          Object.assign(
            voices.find((p) => p.id === data.provider),
            { ready: true, configured: true },
          );
          return reply(prefs);
        case 'voice/voices':
          return reply({ voices: [{ id: 'fish:last', name: 'Fish' }] });
        case 'voice/speak':
          if (!data.voice?.startsWith('local:agency-')) failures.push('unexpected synthesis');
          return route.fulfill({
            contentType: 'audio/wav',
            body: await readFile(join(root, 'internal/studio/web/agency_select.wav')),
          });
        case 'jobs/answer/team':
          return reply(state.presets.find((p) => p.id === 'director'));
        case 'contact/state':
          return reply({
            live: true, localOnly: false, providers: [],
            identities: [{ id: 'desk-email', actor: 'director.lead', room: 'desk', channel: 'email', address: 'office@example.invalid' }],
            grants: [{ id: 'reply', identity: 'desk-email', recipient: 'reader@example.invalid', actor: 'director.lead', remaining: 1, sandbox: false }],
            audit: [{ id: 'audit-1', messageID: 'message-1', verified: true, kind: 'received', actor: 'director.lead', channel: 'email', room: 'desk' }],
            messages: [{ id: 'message-1', identity: 'desk-email', direction: 'inbound', room: 'desk',
              actor: 'director.lead', channel: 'email', status: 'received', created: new Date().toISOString(),
              from: 'reader@example.invalid', to: 'office@example.invalid', text: 'When do you open? PRIVATE_CANARY' }],
          });
        case 'contact/suggest':
          return reply({ text: 'Would Thursday work?' });
        case 'setup/understand':
          return reply({ text: 'Local analysis for review.' });
        case 'hosting':
          return reply(catalog);
        case 'setup/host':
          return reply({
            script: '# setup\n# ' + data.provider,
            consoleURL: 'https://provider.invalid/console',
            steps: ['Check the quote.', 'Use your invitation.'],
            cleanup: 'Remove the server.',
          });
        case 'setup/network':
          return reply({
            connected: true,
            privateNetwork: 'Tailscale',
            links: [
              { id: 'help', name: 'VPN setup', url: 'https://provider.invalid/vpn' },
              { id: 'bad', name: 'Invalid', url: 'javascript:alert(1)' },
            ],
          });
        default:
          failures.push(path);
          return route.fulfill({ status: 404, json: {} });
      }
    });
    const setup = (name) => page.locator('#sheet [data-setup="' + name + '"]');
    const host = (name) => page.locator('[data-host="' + name + '"]');
    const field = (name) => page.locator('#sheet [name="' + name + '"]');
    const requested = (path) => calls.filter((item) => item.path === path);
    const consent = page.locator('#ask button[value=yes]');
    const cancel = page.locator('#ask button[value=cancel]');
    const selected = (name) =>
      field(name)
        .locator('option')
        .evaluateAll((items) => items.map((v) => v.value));
    const openSetup = async () => {
      await page.goto(origin + '/?setup=1&team=launch');
      await field('setup-account').waitFor();
    };
    await openSetup();
    assert.equal(await setup('install').isVisible(), true);
    assert.equal(await field('setup-url').isVisible(), false);
    assert.equal(await setup('test').isVisible(), false);
    assert.match(await page.locator('#setup-recommendation').innerText(), /Ava/);
    assert.deepEqual(await selected('setup-account'), ['', 'refuseless', 'responses']);
    assert.equal(await page.locator('#sheet').evaluate((el) => el.scrollWidth <= el.clientWidth), true);
    await capture('welcome');
    await page.evaluate(await readFile(local.resolve('axe-core/axe.min.js'), 'utf8'));
    const issues = await page.evaluate(async () => {
      const check = await window.axe.run(document.querySelector('#sheet'), {
        runOnly: { type: 'tag', values: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'] },
      });
      return check.violations.map((item) => [item.id, item.nodes.map((node) => node.target)]);
    });
    assert.deepEqual(issues, []);
    await field('setup-starter').selectOption('larger');
    assert.match(await setup('install').innerText(), /1\.2 GB/);
    assert.equal(requested('setup/starter').filter((x) => x.method === 'POST').length, 0);
    await setup('install').click();
    await page.getByText('Retry download', { exact: false }).waitFor();
    await setup('install').click();
    await page.locator('progress[value="600000000"]').waitFor();
    await capture('downloading');
    await page.waitForSelector('#sheet[open]', { state: 'detached' });
    assert.equal(state.defaultModel, 'starter');
    assert.equal(await page.locator('.model-choice select').inputValue(), 'starter');
    assert.match(await page.locator('.team-choice').innerText(), /Launch agency/);
    assert.equal(requested('action').length, 0);
    assert.ok(
      await page.evaluate(() =>
        Object.values(localStorage).some((v) => v.startsWith('device:') && v.includes('Ava')),
      ),
    );

    await openSetup();
    await capture('ready');
    await setup('quick').click();
    await page.waitForSelector('#sheet[open]', { state: 'detached' });
    assert.equal(requested('action').length, 0);
    await openSetup();
    await setup('chatgpt').click();
    await setup('allow').click();
    await page.locator('#setup-login a').waitFor();
    assert.equal(await page.evaluate(() => window.opened), auth.href);
    assert.equal(await page.locator('#setup-login a').getAttribute('href'), auth.href);
    assert.equal(await page.locator('#setup-login code').count(), 0);
    await setup('cancel-login').click();
    await setup('chatgpt').waitFor();
    assert.equal(requested('setup/login').at(-1).data.action, 'cancel');
    account = { ...signedOut, signedIn: true, method: 'chatgpt', state: 'signedIn' };
    await openSetup();
    await page.locator('#sheet .setup-advanced > summary').click();
    await setup('logout').click();
    await consent.click();
    await setup('logout').waitFor({ state: 'detached' });
    await field('setup-account').waitFor();
    assert.equal(requested('setup/login').at(-1).data.action, 'logout');

    state.localOnly = true;
    await openSetup();
    await field('setup-account').selectOption('refuseless');
    await field('setup-key').fill('abl_wait');
    assert.equal(requested('setup/catalog').length, 0);
    await setup('allow').click();
    await page.getByText('Reading available models…').waitFor();
    await pendingModel.promise;
    await field('setup-key').fill('abl_new');
    await field('setup-model').waitFor();
    slowModel();
    assert.equal(requested('setup/catalog').at(-1).data.baseURL, 'https://api.refuseless.com/v1');
    assert.equal(await field('setup-model').inputValue(), 'smart');
    assert.deepEqual(await selected('setup-effort'), ['auto', 'off', 'low', 'high', 'max']);
    assert.equal(await field('setup-effort').locator('option').first().textContent(), 'Automatic · Low');
    await capture('models');
    await field('setup-model').selectOption('simple');
    assert.deepEqual(await selected('setup-effort'), ['auto', 'off', 'high']);
    await field('setup-effort').selectOption('high');
    await setup('test').click();
    await cancel.click();
    assert.equal(requested('action').filter((x) => ['profile', 'test'].includes(x.data.action)).length, 0);
    await field('setup-key').fill('');
    assert.equal(await field('setup-model').count(), 0);
    await setup('back').click();
    await setup('voices').click();
    await field('setup-voice').selectOption('connect:elevenlabs');
    await field('voice-token').fill('voice-key-slow');
    await page.getByText('Finding your ElevenLabs voices…').waitFor();
    await pendingVoice.promise;
    await field('voice-token').fill('voice-key-new');
    await field('setup-voice-choice').waitFor();
    slowVoice();
    assert.deepEqual(await selected('setup-voice-choice'), ['elevenlabs:first', 'elevenlabs:last']);
    assert.deepEqual(await selected('setup-synthesis'), ['eleven-3', 'eleven-4']);
    assert.equal(requested('voice/key').length, 0);
    assert.equal(requested('voice/catalog').at(-1).data.cursor, 'second');
    await field('setup-voice-choice').selectOption('elevenlabs:last');
    await field('setup-synthesis').selectOption('eleven-4');
    await capture('voices');
    await setup('connect-voice').click();
    await setup('done').waitFor();
    assert.equal(requested('voice/key').length, 1);
    assert.equal(requested('voice/key')[0].data.key, 'voice-key-new');
    assert.equal(prefs.voice, 'elevenlabs:last');
    assert.equal(prefs.options.elevenlabs.model, 'eleven-4');
    await setup('done').click();
    await openSetup();
    await setup('voices').click();
    await field('setup-voice').selectOption('connect:fish');
    await field('voice-token').fill('voice-key-fish');
    await field('setup-voice-choice').waitFor();
    assert.deepEqual(await selected('setup-synthesis'), ['fish-1', 'fish-2']);
    await field('voice-token').fill('voice-key-old');
    await setup('legacy-voice').waitFor();
    assert.equal(requested('voice/key').length, 1);
    await field('setup-voice').selectOption('local:default');
    assert.equal(await field('voice-token').count(), 0);
    await setup('back').click();

    state.devices = [{ id: 'secondary', name: 'Tablet', revoked: false }];
    await openSetup();
    await setup('away').click();
    await host('network').click();
    await host('recheck').waitFor();
    assert.match(await page.locator('#hosting-step').innerText(), /Tailscale/);
    assert.equal(await page.locator('#hosting-step a').count(), 1);
    await capture('network');
    await page.locator('.host-more summary').click();
    await host('revoke').click();
    await consent.click();
    await host('revoke').waitFor({ state: 'detached' });
    assert.equal(state.devices[0].revoked, true);
    await host('always').click();
    await field('hosting').selectOption('oracle');
    await host('prepare').click();
    await field('setup-script').waitFor({ state: 'attached' });
    assert.deepEqual(requested('setup/host').at(-1).data, { provider: 'oracle', arch: 'arm64', domain: '' });
    assert.match(await field('setup-script').inputValue(), /oracle/);
    await capture('hosting');
    await field('hosting').selectOption('aws');
    assert.equal(await field('setup-script').count(), 0);
    await host('prepare').click();
    await field('setup-script').waitFor({ state: 'attached' });
    assert.deepEqual(requested('setup/host').at(-1).data, { provider: 'aws', arch: 'amd64', domain: '' });
    await host('invite').click();
    await page.locator('.setup-invite').waitFor();
    await page.keyboard.press('Escape');
    await page.goto(origin + '/#settings=hosting');
    await host('always').click();
    await page.locator('[name=hosting]').selectOption('gcp');
    await host('prepare').click();
    await page.locator('[name=setup-script]').waitFor({ state: 'attached' });
    assert.equal(requested('setup/host').at(-1).data.provider, 'gcp');
    assert.equal(
      await page.evaluate(() =>
        Object.values(localStorage).some((v) => /abl_|voice-key|auth.openai.com/.test(v)),
      ),
      false,
    );
    assert.equal(requested('voice/speak').length, 0);

    state.profiles = [
      {
        id: 'starter',
        provider: 'starter',
        model: 'qwen-light',
        local: true,
        ready: true,
        name: 'Qwen Light',
      },
      { id: 'cloud', provider: 'responses', model: 'remote', local: false, ready: true, name: 'Cloud' },
    ];
    state.defaultModel = 'starter';
    await page.goto(origin + '/?team=launch');
    const addMedia = page.locator('[data-action=localMedia]');
    const brief = page.locator('#brief');
    const chooser = page.locator('.model-choice select');
    const photo = {
      name: 'fixture.png',
      mimeType: 'image/png',
      buffer: Buffer.from(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+XzJ0AAAAASUVORK5CYII=',
        'base64',
      ),
    };
    await brief.fill('My original brief');
    await chooser.selectOption('cloud');
    assert.equal(await addMedia.count(), 0);
    await chooser.selectOption('starter');
    assert.match(await addMedia.innerText(), /Add a photo/);
    await addMedia.click();
    assert.equal(await field('local-file').getAttribute('accept'), 'image/jpeg,image/png');
    await field('local-file').setInputFiles(photo);
    assert.equal(requested('setup/understand').length, 0);
    await page.keyboard.press('Escape');
    assert.equal(await brief.inputValue(), 'My original brief');
    await addMedia.click();
    await field('local-file').setInputFiles(photo);
    await field('media-prompt').fill('What is pictured?');
    await page.locator('[data-media=read]').click();
    await field('media-notes').waitFor();
    assert.deepEqual(requested('setup/understand')[0].data, {
      kind: 'image',
      data: photo.buffer.toString('base64'),
      prompt: 'What is pictured?',
    });
    assert.equal(await brief.inputValue(), 'My original brief');
    await field('media-notes').fill('Reviewed note');
    await page.locator('[data-media=append]').click();
    assert.equal(await brief.inputValue(), 'My original brief\n\nReviewed note');
    await chooser.selectOption('cloud');
    assert.equal(await brief.inputValue(), 'My original brief\n\nReviewed note');
    state.profiles[0].model = 'lfm-omni';
    state.profiles[0].name = 'Liquid Omni';
    await page.reload();
    await addMedia.waitFor();
    await capture('composer');
    await addMedia.click();
    const recording = await readFile(join(root, 'internal/studio/web/agency_select.wav'));
    await field('local-file').setInputFiles({ name: 'test.wav', mimeType: 'audio/wav', buffer: recording });
    assert.equal(requested('setup/understand').length, 1);
    await page.locator('[data-media=read]').click();
    await field('media-notes').waitFor();
    assert.equal(requested('setup/understand')[1].data.kind, 'audio');
    assert.equal(requested('setup/understand')[1].data.data, recording.toString('base64'));
    await capture('media');
    await page.keyboard.press('Escape');
    assert.equal(await brief.inputValue(), '');
    assert.equal(requested('action').filter((call) => call.data.action === 'run').length, 0);

    state.localOnly = true;
    prefs.voice = 'local:default';
    offline.voices = [
      { id: 'local:agency-female', name: 'Alto · Liquid', preview: true },
      { id: 'local:agency-male', name: 'Baritone · Liquid', preview: true },
      ...offline.voices,
    ];
    await openSetup();
    await setup('voices').click();
    const beforeLocalVoice = requested('action').length;
    for (const id of ['local:agency-female', 'local:agency-male']) {
      await field('setup-voice').selectOption(id);
      assert.equal(await setup('allow').count(), 0);
      await setup('preview').click();
      await page.locator('#setup-preview audio').waitFor();
      assert.equal(requested('voice/speak').at(-1).data.voice, id);
      assert.equal(await page.locator('#ask').isVisible(), false);
    }
    await setup('finish').click();
    await setup('done').waitFor();
    assert.equal(prefs.voice, 'local:agency-male');
    assert.equal(state.localOnly, true);
    assert.equal(requested('action').length, beforeLocalVoice);
    await setup('done').click();

    state.localOnly = false;
    state.jobs = [{
      id: 'answer', title: 'Review this request', room: 'desk', preset: 'director', model: 'starter',
      status: 'done', brief: 'Report an arrival.', result: 'A new message is ready for review.\nNo reply has been sent.',
      progress: 100, revision: 1, owner: 'owner', home: 'first-visit', source: 'schedule/review',
      artifacts: [], created: new Date().toISOString(), updated: new Date().toISOString(),
    }];
    state.events = [
      { id: 'arrived', cause: 'audit-1', kind: 'contact.verified', room: 'desk', actor: 'director.lead',
        text: 'email · received', seq: 1, at: new Date().toISOString() },
      { id: 'awakened', cause: 'arrived', job: 'answer', kind: 'wake', room: 'desk', actor: 'scheduler',
        text: 'Review an arrival', seq: 2, at: new Date().toISOString() },
      { id: 'done', job: 'answer', kind: 'complete', room: 'desk', actor: 'director.lead',
        text: 'Review complete', progress: 100, seq: 3, at: new Date().toISOString() },
    ];
    await page.goto(origin + '/?team=director#job=answer');
    await page.locator('#personal-result').waitFor();
    assert.equal(await page.locator('#personal-result').innerText(), state.jobs[0].result);
    assert.equal(await page.locator('.diagram').count(), 0);
    assert.equal(await page.locator('#main').evaluate((el) => el.scrollWidth <= el.clientWidth), true);
    await capture('answer');
    await page.evaluate(() => {
      Object.defineProperty(navigator, 'clipboard', { value: { writeText: async (text) => { window.copied = text; } } });
    });
    await page.locator('[data-action=copyResult]').click();
    assert.equal(await page.evaluate(() => window.copied), state.jobs[0].result);
    await page.getByRole('link', { name: 'How it happened' }).click();
    await page.locator('.team-view .node').first().waitFor();
    await page.locator('.show-output').click();
    await page.getByRole('link', { name: 'Review private message' }).click();
    await page.locator('[data-contact=suggest]').click();
    await page.locator('[name=excerpt]').fill('Unrelated text');
    await page.locator('[name=instruction]').fill('Ask about Thursday.');
    const review = page.locator('[data-contact-form=suggest] button[type=submit]');
    await review.click();
    await page.getByText('Select an exact passage from the incoming message.').waitFor();
    assert.equal(requested('contact/suggest').length, 0);
    await page.locator('[name=excerpt]').fill('When do you open?');
    await capture('reply');
    await review.click();
    await cancel.click();
    assert.equal(requested('contact/suggest').length, 0);
    await review.click();
    await consent.click();
    await page.locator('[data-contact-form=draft]').waitFor();
    assert.equal(await page.locator('[name=text]').inputValue(), 'Would Thursday work?');
    assert.equal(requested('contact/suggest').length, 1);
    const draftRequest = requested('contact/suggest')[0].data;
    assert.equal(draftRequest.excerpt, 'When do you open?');
    assert.equal(draftRequest.confirm, true);
    assert(!JSON.stringify(draftRequest).includes('PRIVATE_CANARY'));
    assert.equal(requested('contact/action').length, 0);
    await page.keyboard.press('Escape');
    state.jobs = [];
    state.events = [];

    state.defaultModel = '';
    state.profiles = [];
    scans = [
      {
        id: 'ollama',
        name: 'Ollama',
        provider: 'ollama',
        baseURL: 'http://127.0.0.1:11434',
        method: 'local',
        configured: true,
        live: true,
        models: [{ id: 'ignore-embed' }, { id: 'ignore:cloud' }, { id: 'local-text' }],
      },
    ];
    await openSetup();
    await setup('quick').click();
    await page.waitForSelector('#sheet[open]', { state: 'detached' });
    assert.equal(state.profiles[0].model, 'local-text');
    assert.equal(prefs.fast, state.defaultModel);
    assert.deepEqual(
      requested('action')
        .slice(-3)
        .map((x) => x.data.action),
      ['profile', 'test', 'defaultModel'],
    );
    assert.deepEqual(failures, []);
  } finally {
    await context.close();
  }
}

test(
  'android campaign Use this team opens the installer handoff and keeps the choice',
  { timeout: 60000 },
  async (t) => {
    const { browser, origin } = await fixture(t);
    const context = await browser.newContext({
      userAgent:
        'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.6099.144 Mobile Safari/537.36',
      viewport: { width: 412, height: 915 },
    });
    const page = await context.newPage();
    page.setDefaultTimeout(12000);
    await page.goto(origin + '/launch/?team=launch');
    const href = await page.locator('a[data-team=launch]').getAttribute('href');
    assert.match(href, /^intent:\/\/team\/launch#Intent;scheme=agency;package=xyz\.etellis\.agency\.studio;/);
    assert.match(decodeURIComponent(href), /team=launch/);
    assert.equal(await page.locator('a.use.glass').getAttribute('href'), '/?team=launch');
    assert.equal(await page.evaluate(() => localStorage.getItem('agency.pending-team')), 'launch');
    await context.close();
  },
);

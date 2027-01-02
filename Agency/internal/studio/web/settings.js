import {
  h,
  icon,
  byID,
  btn,
  human,
  stamp,
  field,
  area,
  select,
  checkbox,
  profileOptions,
  submit,
  tagList,
  count,
} from './ui.js';
import { continuity } from './continuity.js';
import { header } from './office.js';

export const providers = [
  ['ollama', 'Ollama'],
  ['mlx', 'MLX server'],
  ['lmstudio', 'LM Studio'],
  ['compatible', 'OpenAI-compatible'],
  ['codex', 'ChatGPT'],
  ['responses', 'OpenAI Responses'],
  ['openai', 'OpenAI Chat'],
  ['anthropic', 'Anthropic'],
  ['gemini', 'Google Gemini'],
  ['openrouter', 'OpenRouter'],
];
const efforts = [
  'inherit',
  'none',
  'off',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
  'ultra',
  'persistent',
].map((x) => [x, human(x)]);
const formatModel = (p) => {
  if (p.provider === 'apple') return 'Apple Intelligence';
  if (p.provider === 'starter') return 'Downloaded model';
  if (p.provider === 'compatible' && p.baseURL === 'https://api.refuseless.com/v1') return 'Refuseless';
  return providers.find(([id]) => id === p.provider)?.[1] || human(p.provider);
};
const sectionNav = [
  ['models', 'Models', 'model'],
  ['voice', 'Voices', 'wave'],
  ['contacts', 'Contacts', 'room'],
  ['devices', 'Devices', 'screen'],
  ['hosting', 'Hosting', 'office'],
  ['privacy', 'Privacy', 'shield'],
];
const isLocalhost = ['localhost', '127.0.0.1', '[::1]'].includes(globalThis.location?.hostname);
export function settings(s, id) {
  return h`${header('Settings', '', btn('setup', 'Setup', 'cog'))}
   <nav class="tabs settings-tabs" aria-label="Preferences">${sectionNav.filter(([key]) => key !== 'contacts' || s.me.owner).map(([key, label, ic]) => h`<a href="#settings=${key}" ${key === id && h`aria-current="page"`}>${icon(ic, 17)} ${label}</a>`)}</nav>
   <div id="setting-content">${['voice', 'hosting', 'contacts'].includes(id) ? h`<p>Loading settings…</p>` : id === 'devices' ? devices(s) : id === 'privacy' ? privacy(s) : models(s)}</div>`;
}
function privacy(s) {
  return h`<section><h2>Office privacy</h2>${localPolicy(s)}
    <div class="list-item"><div><h3>Office host</h3><p>${s.host} · ${location.origin}</p>
    <small>${isLocalhost ? 'This browser is on the office host.' : location.protocol === 'https:' ? 'This session uses HTTPS.' : 'This connection lacks HTTPS. Do not send private material.'}</small></div>${btn('signout', 'Disconnect', 'logout')}</div></section>
   <section><h2>Appearance</h2><div class="list-item"><p>Choose a color, window and finish on this device.</p><div class="actions">${btn('appearance', 'Appearance', 'grid')}</div></div></section>
   <section><h2>Credits</h2><p><a class="link" href="/agency-signature-OFL.txt">Agency Signature</a> is a custom lettering subset of <a class="link" href="/instrument-sans-OFL.txt">Instrument Sans</a>. Both fonts ship under the SIL Open Font License. The optical controls use <a href="/glisse-LICENSE.txt" class="link">Glisse</a> by Kelvin Zhang. The grain adapts <a class="link" href="/magicui-LICENSE.txt">Magic UI</a>. The office uses original AI-generated architectural and astronomical artwork.</p></section>`;
}
function localPolicy(s) {
  return h`<div class="policy list-item"><div class="policy-lock" aria-hidden="true">${icon(s.localOnly ? 'lock' : 'office', 24)}</div><div><h3>${icon('shield', 17)} ${s.localOnly ? 'Local models only' : 'Hosted models allowed'}</h3>
    <p>${s.localOnly ? 'Inference is restricted to local profiles on the office host.' : 'Check model destinations before sharing private work. Hosted services can incur charges.'}</p></div>
    ${btn('localPolicy', s.localOnly ? 'Allow hosted models' : 'Use local only', '', '', 'outline')}</div>`;
}
function models(s) {
  return h`<section>${localPolicy(s)}
    <div class="section-head"><h2>Model profiles</h2>${btn('profile', 'Add profile', 'plus', '', 'solid')}</div>
    <div class="profiles">${s.profiles.map(
      (p) => h`<article class="profile">
      <div class="between"><h3>${p.name}</h3><span class="status ${p.ready ? 'done' : 'paused'}"><i></i>${p.ready ? 'Configured' : 'Needs setup'}</span></div>
      <p>${formatModel(p)} · ${p.model} · ${p.local ? 'Local' : 'Hosted'}</p>
      <dl class="model-facts">
        <div><dt>Reasoning</dt><dd>${p.effort || 'Inherit'} ${icon('right', 12)} ${p.effectiveEffort || 'Unknown'}</dd></div>
        ${p.context > 0 && h`<div><dt>Context</dt><dd>${p.context.toLocaleString()}</dd></div>`}
        <div><dt>Tools</dt><dd>${p.tools ? 'Enabled' : 'None'}</dd></div>
        ${(p.inputPrice > 0 || p.outputPrice > 0) && h`<div><dt>Per million tokens</dt><dd>$${p.inputPrice} in · $${p.outputPrice} out</dd></div>`}
      </dl>
      <div class="actions">${s.me.owner && p.ready && (p.local || !s.localOnly) && (s.defaultModel === p.id ? h`<span class="status done">${icon('check', 15)}Default for briefs</span>` : btn('makeDefault', 'Use for new briefs', 'check', p.id))}${btn('testProfile', 'Test connection', 'refresh', p.id)}${!['starter', 'apple'].includes(p.provider) && h`${btn('discover', 'Find models', 'search', p.id)}${btn('profile', 'Edit', 'edit', p.id, 'linkish')}`}</div></article>`,
    )}</div>
    <p class="note">Use Setup to connect ChatGPT or download a local model. Signing in does not run a test or start a brief.</p></section>`;
}
export function profileForm(p = {}) {
  return h`<form data-form="profile" data-id="${p.id || ''}" class="stack">
    ${field('name', 'Profile name', p.name, { required: true, placeholder: 'My local model' })}
    ${select('provider', 'Provider', providers, p.provider || 'ollama')}
    <label class="field"><span>Model ID</span><input name="model" list="profile-models" value="${p.model}" autocomplete="off" required placeholder="Exact model ID">
      <datalist id="profile-models"></datalist></label>
    <div class="stack" id="credentials">
      ${field('baseURL', 'Base URL', p.baseURL, { type: 'url', placeholder: 'Use provider default', hint: 'Use HTTPS for remote services. Keep keys out of the URL.' })}
      ${field('key', 'API key', '', { type: 'password', autocomplete: 'new-password', placeholder: p.id ? 'Keep existing credential' : 'Use host credential, if configured', hint: 'Saved in the host’s credential store.' })}
    </div>
    <div class="prompt-box" id="codex-access" hidden><h3>ChatGPT</h3><p>Sign in through Setup. Requests use your eligible plan.</p>${btn('setup', 'Open setup', 'cog')}</div>
    <div class="actions">${btn('profileCatalog', 'Find models and reasoning', 'search')}<small role="status" id="profile-catalog-status"></small></div>
    <details class="advanced"><summary>Reasoning, limits &amp; pricing</summary><div class="stack">
      ${field('maxOutput', 'Maximum output per job step', p.maxOutput || 0, { type: 'number', min: 0, max: 32768, hint: '0 uses the step default. The signed-in CLI manages its own response length.' })}
      ${select('effort', 'Requested effort', [['auto', 'Automatic'], ...(!p.effort || ['inherit', 'auto'].includes(p.effort) ? [] : [[p.effort, human(p.effort) + ' · saved']])], p.effort || 'auto', 'Find models to see supported levels. Test the connection to verify its effective setting.')}
      <div class="cols">
        ${field('context', 'Context tokens', p.context || 8192, { type: 'number', min: 1 })}
        ${field('concurrency', 'Parallel calls', p.concurrency || 1, { type: 'number', min: 1, max: 32 })}
        ${field('inputPrice', 'Input $ / 1M', p.inputPrice || 0, { type: 'number', min: 0, step: 'any' })}
        ${field('outputPrice', 'Output $ / 1M', p.outputPrice || 0, { type: 'number', min: 0, step: 'any' })}
      </div>${checkbox('tools', 'Model supports tool calls', p.tools)}
    </div></details>
    ${submit('Save profile', 'check')}
  </form>`;
}
function devices(s) {
  return h`<section><div class="section-head"><h2>Paired devices</h2>${
    s.me.owner &&
    h`<div class="actions">${btn('inviteDevice', 'Link my device', 'phone')}
      ${btn('pair', 'Pair a device', 'plus', '', 'solid')}</div>`
  }</div>
  <p>${s.me.owner ? 'Link a device you own, or pair a teammate with access to selected rooms.' : 'Ask an owner for access to additional rooms or devices.'}</p>
  ${s.devices.map(
    (
      d,
    ) => h`<div class="list-item"><div><h3>${d.name}</h3><p>${d.owner ? 'Owner' : count(d.rooms?.length || 0, 'room')} · Paired ${stamp(d.created)}</p></div>
   ${d.revoked ? h`<small>Revoked</small>` : btn('revoke', 'Revoke', 'close', d.id, 'danger')}</div>`,
  )}
  ${s.devices.length === 0 && h`<p class="note">No other devices are paired.</p>`}</section>${continuity(s)}`;
}
export function pairForm(s) {
  return h`<form data-form="pair" class="stack">
    ${field('name', 'Device name', '', { required: true, placeholder: 'My iPad' })}
    <fieldset><legend>Rooms this device can access</legend>
    ${s.rooms.map((r) => checkbox('rooms', r.name, false, r.id))}
    ${!s.rooms.length && h`<p>Create a room first to grant limited access.</p>`}
    </fieldset>
    ${checkbox('owner', 'Grant owner access to the whole office')}
    <p class="note">Owner access includes private work and settings. Prefer selected rooms whenever possible.</p>
    ${submit('Create pairing token', 'lock')}</form>`;
}
export function showToken(token) {
  return h`<div class="stack"><p>Enter this token in Agency on the other device. Copy it now, then close this sheet.</p>
    <label class="field"><span>Private token</span><textarea name="deviceToken" rows="3" readonly>${token}</textarea></label>
    <div class="actions">${btn('copyToken', 'Copy token', 'copy')}${btn('close', 'Done', 'check', '', 'solid')}</div>
    <p class="note">${isLocalhost ? 'This page uses loopback. A separate device needs a trusted HTTPS route to your host.' : 'Connect to ' + location.origin + '.'} Revoke access if a token is exposed.</p></div>`;
}
export function agentForm(s, a) {
  const registered = Boolean(byID(s.agents, a.id));
  return h`<form class="stack" data-form="agent" data-id="${a.id}">
    <div class="between"><b>${a.role}</b><small class="mono">${a.id}</small></div>
    <p>${a.mission}</p>
    <h3>Allowed actions</h3>${tagList(a.tools)}
    <dl class="facts"><dt>Memory</dt><dd>${a.memory}</dd><dt>Data</dt><dd>${a.data?.join(', ') || 'None'}</dd>
       <dt>Skills</dt><dd>${a.skills?.join(', ') || 'None'}</dd><dt>Plugins</dt><dd>${a.plugins?.join(', ') || 'None'}</dd>
       <dt>MCP</dt><dd>${a.mcp?.join(', ') || 'None'}</dd></dl>
    <details><summary>Read role instructions</summary><p class="prose">${a.prompt}</p></details>
    ${
      registered &&
      h`<div class="cols">
      ${select('model', 'Reasoning model', [['', 'Inherit from run'], ...profileOptions(s)], a.model || '')}
      ${select('effort', 'Effort', efforts, a.effort || 'inherit')}
    </div><details class="advanced"><summary>Memory, instructions &amp; restrictions</summary><div class="stack">
        ${select(
          'memory',
          'Memory scope',
          ['none', 'job', 'room', 'project', 'office'].map((x) => [x, human(x)]),
          a.memory,
        )}
        ${area('mission', 'Mission', a.mission)}${area('prompt', 'Instructions', a.prompt, '', 7)}
        <fieldset><legend>Keep these tools</legend>${(a.tools || []).map((t) => checkbox('tools', t, true, t))}</fieldset>
      </div></details><a href="#settings=voice" class="link">Choose an assigned voice ${icon('wave', 16)}</a>${submit('Save routing', 'check')}`
    }
  </form>`;
}
export const budget = (n) =>
  field('budget', 'Token budget', n || 0, {
    type: 'number',
    min: 0,
    hint: 'Leave at 0 for the office default.',
  });
export const zoneDefault = () => Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
export function timeAt(date, zone) {
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat('en-GB', {
      timeZone: zone,
      hourCycle: 'h23',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
    })
      .formatToParts(date)
      .map((x) => [x.type, x.value]),
  );
  return `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}`;
}
export function instant(wall, zone) {
  const input = Date.parse(wall + 'Z');
  if (!Number.isFinite(input)) throw new Error('Choose a valid local date and time.');
  let guess = input;
  for (let i = 0; i < 3; i++) guess += input - Date.parse(timeAt(guess, zone) + 'Z');
  if (timeAt(guess, zone) !== wall)
    throw new Error('This local time does not exist in the chosen zone. Select a different time.');
  if ([3600000, -3600000, 1800000, -1800000].some((d) => timeAt(guess + d, zone) === wall))
    throw new Error('Daylight saving time makes this time ambiguous. Use UTC to select the exact moment.');
  return new Date(guess).toISOString();
}
export function scheduleForm(s, sc = {}) {
  const zone = sc.zone || zoneDefault();
  const at = sc.at ? new Date(sc.at) : new Date(Date.now() + 3600000);
  return h`<form class="stack" data-form="schedule" data-id="${sc.id || ''}">
    ${field('name', 'Name', sc.name, { required: true })}
    ${area('brief', 'Assignment', sc.brief)}
    <div class="cols">${select('preset', 'Team', s.presets, sc.preset)}
      ${select('model', 'Model', profileOptions(s), sc.model)}</div>
    ${select('room', 'Room', [['', 'New room'], ...s.rooms], sc.room)}
    <div class="cols">
      ${field('at', 'First run', timeAt(at, zone), { type: 'datetime-local' })}
      ${field('zone', 'IANA time zone', zone, { required: true, placeholder: 'Europe/London' })}
    </div>
    ${field('interval', 'Repeat every (seconds)', sc.interval || 0, { type: 'number', min: 0, hint: '0 runs once per trigger. Recurrences start at 60 seconds.' })}
    <details class="advanced"><summary>Triggers, quiet hours &amp; limits</summary><div class="stack">
      ${select('trigger', 'Event trigger', [['', 'Time'], ...['message', 'received', 'inbound', 'context', 'approval', 'complete', 'failed', 'evidence', 'manual'].map((k) => [k, human(k)])], sc.trigger || '')}
      ${select('parent', 'After schedule', [['', 'Independent'], ...s.schedules.filter((x) => x.id !== sc.id)], sc.parent || '')}
      <div class="cols">${field('quietStart', 'Quiet from', sc.quietStart, { type: 'time' })}${field('quietEnd', 'Until', sc.quietEnd, { type: 'time' })}</div>
      ${select(
        'notify',
        'Interruptions',
        [
          ['', 'Office default'],
          ['decisions', 'Decisions only'],
          ['always', 'All updates'],
          ['never', 'Quiet'],
        ],
        sc.notify || '',
      )}
      ${budget(sc.budget)}
      ${checkbox('paused', 'Keep paused', sc.paused)}
    </div></details>
    ${submit('Save schedule', 'calendar')}</form>`;
}
export function jobForm(s, preset, model, brief = '', room = '', branch = false) {
  return h`${!branch && area('brief', 'Brief', brief, 'Describe the outcome you want.')}
     ${select('preset', 'Team', s.presets, preset)}
     ${select('model', 'Profile', profileOptions(s), model)}
     ${!branch && select('room', 'Room', [['', 'Create a room'], ...s.rooms], room)}
     ${!branch && budget(0)}${submit(branch ? 'Create branch' : 'Assign work', branch ? 'branch' : 'arrow')}`;
}
export function cleanTeam(p) {
  // Export a structural template only. New agents get fresh identities and no external grants.
  return {
    id: p.id,
    name: p.name,
    summary: p.summary,
    version: p.version,
    kind: p.kind,
    custom: true,
    trigger: p.trigger || 'On request',
    output: p.output || 'Reviewed work',
    access: ['Current brief', 'Room artifacts'],
    edges: p.edges,
    roles: p.roles.map((r) => ({
      id: r.id,
      name: r.name,
      x: r.x,
      y: r.y,
      partners: r.partners.map((a) => ({
        id: a.id,
        role: a.role,
        name: a.name,
        mission: a.mission,
        tools: a.tools?.filter((t) => ['read', 'evidence', 'draft'].includes(t)) || [],
        model: '',
        voice: 'local',
        memory: 'room',
        prompt: a.mission,
        skills: [],
        effort: 'inherit',
        mcp: [],
        plugins: [],
        data: ['brief'],
      })),
    })),
  };
}
export function presetForm(p, copy = false) {
  const data = copy ? cleanTeam(p) : p;
  if (copy) {
    data.id = 'team-' + newId().slice(0, 10);
    data.name = p.name + ' copy';
    data.version = 1;
  }
  return h`<form class="stack" data-form="preset">
    <p>${copy ? 'The copy starts with restricted access. Review its roles before saving.' : 'Edit role definitions, identities and one-based route pairs. Keep private information out of shareable templates.'}</p>
    <div class="mono">${area('definition', 'Team definition', JSON.stringify(data, null, 2), '', 16)}</div>
    ${submit(copy ? 'Create copy' : 'Save version', 'check')}</form>`;
}
export function newId() {
  if (crypto.randomUUID) return crypto.randomUUID();
  return [...crypto.getRandomValues(new Uint8Array(16))].map((b) => b.toString(16).padStart(2, '0')).join('');
}

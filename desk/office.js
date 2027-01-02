import {
  clamp,
  submit,
  h,
  icon,
  btn,
  ib,
  byID,
  options,
  status,
  when,
  stamp,
  human,
  fragment,
  sorted,
  access,
  count,
  short,
  profileOptions,
  area,
  field,
  empty,
  displayAgent,
  artifact,
  isActive,
} from './ui.js';
import { conflicts, executionDetails } from './continuity.js';
import { attachmentButton, canAttach } from './attachments.js';
import { repeatable, timing } from './repeat.js';
import { mediaButton } from './local-media.js';
import { pairMark, tracePanel, traceFeed } from './trace.js';

export const nav = [
  ['home', 'Office', 'home'],
  ['jobs', 'All work', 'folder'],
  ['rooms', 'Rooms', 'room'],
  ['teams', 'Teams', 'team'],
  ['schedules', 'Schedules', 'calendar'],
  ['decisions', 'Decisions', 'review'],
];
export const titleOf = (job) => job.title || short(job.brief, 72);
export const brand = () => h`<a class="brand" href="#home" aria-label="Agency home">Agency</a>`;
// Use a single real, permitted run. A decision or disconnection coasts.
export function flightPace(job) {
  if (job?.status === 'running') {
    const p = clamp(Number(job.progress) || 0, 0, 100) / 100;
    return 0.9 + 2.45 * p * p;
  }
  return isActive(job) ? 0.24 : 0.55;
}
const port = (job) => h`<div class="port-mount">
  <button type="button" class="port" data-observatory data-pace="${flightPace(job)}" aria-label="View through the window">
    <span class="bezel"><span class="seat"><span class="pane"></span></span></span>
    <span class="lens-command" aria-hidden="true">${icon('pause', 14)}${icon('play', 14)}</span>
  </button></div>`;
export function appearance(feedback = {}) {
  const selected = document.documentElement.dataset;
  const sections = [
    [
      'window',
      'Window',
      [
        ['observatory', 'Observatory'],
        ['coast', 'Coast'],
      ],
    ],
    [
      'finish',
      'Finish',
      [
        ['limestone', 'Limestone'],
        ['crystal', 'Crystal'],
        ['sea', 'Sea glass'],
        ['titanium', 'Titanium'],
      ],
    ],
  ];
  return h`<div class="finishes">
    <fieldset><legend>Color</legend>
      <div class="appearance-keys">${['System', 'Light', 'Dark'].map(
        (label) => h`<label>
        <input type="radio" name="appearance" value="${label.toLowerCase()}" ${selected.appearance === label.toLowerCase() && h`checked`}>
        <span>${icon(label === 'System' ? 'screen' : label === 'Light' ? 'sun' : 'moon', 16)}${label}</span>
      </label>`,
      )}
      <i aria-hidden="true"></i></div>
    </fieldset>
    ${sections.map(
      ([key, name, list]) => h`<fieldset><legend>${name}</legend>
      <div class="${key}-samples">${list.map(
        ([
          value,
          label,
        ]) => h`<button type="button" data-sample="${key}" data-action="sample" data-id="${value}" aria-pressed="${selected[key] === value}">
        <i class="sample-${value}"></i><span>${label}</span>
      </button>`,
      )}</div>
    </fieldset>`,
    )}
    <fieldset class="feedback-options"><legend>Feedback</legend>
      <div>
        <label><input type="checkbox" data-feedback="sound" ${feedback.sound && h`checked`}> Sounds</label>
        ${feedback.supported && h`<label><input type="checkbox" data-feedback="haptics" ${feedback.haptics && h`checked`}> Haptics</label>`}
      </div>
      <div class="audition">
        <select aria-label="Feedback to preview">
          <option value="complete">Completed</option><option value="review">Decision</option>
          <option value="attention">Needs attention</option><option value="select">Team key</option>
          <option value="switch">Appearance</option><option value="step">Time step</option>
          <option value="send">Begin work</option><option value="lift">Pick up</option>
          <option value="dock">Hang up</option>
        </select>
        ${btn('previewSound', 'Preview', 'play', '', 'soft', !feedback.sound && !feedback.haptics && h`disabled`)}
      </div>
    </fieldset>
    <p class="note">Saved on this device. Tap the Observatory window to pause the sky.</p>
    <div class="actions end">${btn('close', 'Done', 'check', '', 'solid')}</div>
  </div>`;
}
const finishControl = () =>
  h`<button data-action="appearance" class="finish-control" title="Window and finish" aria-label="Appearance, window and finish"><i class="sample-current"></i><span>Appearance</span></button>`;
export function loginForm(error = '') {
  return h`<main class="gateway">
    <header>${brand()}</header>${port()}
    <section class="entry-form"><form data-form="login" class="stack">
      <div class="keyhole" aria-hidden="true">${pairMark(1)}</div>
      <h1>Open your office</h1>
      <p>Enter a pairing token from a connected device or use your private office token.</p>
      ${field('token', 'Access token', '', { type: 'password', autocomplete: 'current-password', required: true })}
      <div class="form-error" role="alert">${error}</div>
      ${submit('Connect')}
      <small class="note">${icon('shield', 16)} ${location.origin}</small>
    </form></section>
  </main>`;
}
export function rail(s, route) {
  const pending = s.decisions.filter((x) => x.status === 'pending').length + Object.keys(s.edits || {}).length;
  const recent = sorted(s.jobs).slice(0, 6);
  return h`<div class="brandline">${brand()}${ib('menuClose', 'Close menu', 'close', '', 'only-mobile')}</div>
    <button class="new-brief btn solid" data-action="new">${icon('plus', 18)} New brief <kbd>⌘ K</kbd></button>
    <nav aria-label="Office">
      ${nav.map(([id, label, ic]) => h`<a href="#${id}" ${(route.page === id || route.page + 's' === id || (route.page === 'job' && id === 'jobs')) && h`aria-current="page"`}>${icon(ic, 19)}${label}${id === 'decisions' && pending > 0 && h`<b class="badge">${pending}</b>`}</a>`)}
    </nav>
    ${recent.length > 0 && h`<div class="recents"><h2 class="eyebrow">Recent work</h2><nav aria-label="Recent work">${recent.map((j) => h`<a href="${fragment('job', j.id)}" title="${titleOf(j)}" ${route.page === 'job' && route.id === j.id && h`aria-current="page"`}><span class="status ${j.status}"><i></i></span><span class="truncate">${titleOf(j)}</span></a>`)}</nav></div>`}
    <div class="rail-foot">
      <nav aria-label="Preferences">
        <a href="#settings=voice" ${route.page === 'settings' && route.id === 'voice' && h`aria-current="page"`}>${icon('wave')} Voices</a>
        <a href="#settings=models" ${route.page === 'settings' && route.id !== 'voice' && h`aria-current="page"`}>${icon('cog')} Settings</a>
      </nav>
      <button type="button" class="link" data-action="talk">${icon('phone', 17)} Director conversation</button>
      ${finishControl()}<button type="button" class="link" data-action="help">${icon('help', 17)} Keyboard shortcuts</button>
      <div class="hostline"><span class="host-icon">${icon('screen', 19)}</span><div><strong class="truncate" title="${s.host}">${s.host || 'Office host'}</strong><small>${s.localOnly ? 'Local models only' : 'Hosted models allowed'}</small></div></div>
    </div>`;
}
export function topbar(s, route) {
  const theme = document.documentElement.dataset.theme;
  const label = theme === 'dark' ? 'Switch to light appearance' : 'Switch to dark appearance';
  const active = route.page === 'job' ? 'jobs' : route.page === 'room' ? 'rooms' : route.page;
  const pending = s.decisions.filter((d) => d.status === 'pending').length + Object.keys(s.edits || {}).length;
  const home = active === 'home';
  return h`<div class="identity">${ib('menu', 'Open menu', 'menu', '', 'pull-menu', h`aria-controls="rail" aria-expanded="false"`)}
    <div class="mobile-wordmark">${brand()}</div></div>
    <nav class="glass-nav optic" data-lens aria-label="Workspace">
      ${nav.slice(0, 4).map(([id, label]) => h`<a href="#${id}" ${id === active && h`aria-current="page"`}>${id === 'jobs' ? 'Work' : label}</a>`)}
    </nav>
    <div class="tools">
      ${!home && h`<button class="ib optic add-brief" title="New brief" aria-label="New brief" data-lens data-action="new">${icon('plus', 21)}</button>`}
      <a class="ib decisions-key optic" data-lens href="#decisions" aria-label="Decisions${pending ? ', ' + pending + ' waiting' : ''}" title="Decisions">${icon('review', 19)}${pending > 0 && h`<b>${pending}</b>`}</a>
      <div class="tool-glass optic" data-lens>
        ${ib('search', 'Find work, rooms, or teams', 'search')}
        <button type="button" class="ib day-key" data-action="theme" aria-label="${label}" title="${label}">${icon('sun')}${icon('moon')}</button>
        <a class="ib" href="#settings=models" aria-label="Settings" title="Settings">${icon('cog', 19)}</a>
      </div>
    </div>
    <button id="sync" data-action="sync" class="online" title="Check connection"><span></span>Connected</button>`;
}
export function header(title, desc, extra) {
  return h`<header class="heading"><div><h1>${title}</h1>${desc && h`<p>${desc}</p>`}</div><div class="actions">${extra}</div></header>`;
}
function badgeFor(p) {
  const id = p?.id;
  const ix = [
    'director',
    'pair',
    'studio',
    'research',
    'launch',
    'overnight',
    'life',
    'inbox',
    'operations',
    'watch',
    'checkout',
    'solo',
  ].indexOf(id);
  return h`<span class="team-mark">${pairMark(Math.max(0, ix), p?.roles?.length > 1 ? 2 : 1)}</span>`;
}
const deskTeams = [
  ['director', 'Director'],
  ['pair', 'Code'],
  ['studio', 'Studio'],
  ['research', 'Research'],
  ['launch', 'Launch'],
];
const prompts = {
  director: 'What’s on your mind?',
  pair: 'What are we building?',
  studio: 'Give the studio a brief.',
  research: 'What should we look into?',
  launch: 'What are we launching?',
  checkout: 'What should we test?',
  overnight: 'What should be ready when you return?',
  inbox: 'What needs a reply?',
  watch: 'What should we watch for?',
};
function lineup(p) {
  const roles = p?.roles || [];
  const count = roles.reduce((n, r) => n + (r.partners?.length || 1), 0);
  return h`<span class="team-size">${count} ${count === 1 ? 'agent' : 'agents'}</span>`;
}
export function composer(s, draft) {
  const p = byID(s.presets, draft.preset),
    model = byID(s.profiles, draft.model);
  const ready = deskTeams.filter(([id]) => byID(s.presets, id));
  const extra = !ready.some(([id]) => id === p?.id);
  return h`<form data-form="run" class="composer">
    <div class="instrument">
      <div class="face">
        <div class="station">
          <button type="button" class="team-choice" data-action="pick">${badgeFor(p)}<span class="truncate">${p?.name || 'Select a team'}</span>${icon('down', 15)}</button>
          <button class="access-key" type="button" data-action="preset" data-id="${p?.id}" title="Team and permissions">${lineup(p)}<span class="sr"> Review team and permissions</span>${icon('info', 16)}</button>
        </div>
        <label for="brief" class="sr">Brief for your team</label>
        <textarea id="brief" name="brief" rows="3" required placeholder="${prompts[p?.id] || 'What do you need?'}" maxlength="32000" aria-describedby="brief-tip">${draft.brief}</textarea>
        <div class="readout">
          ${p?.id === 'checkout' ? h`<span class="fixture-label">${icon('code', 17)}Local test · no model</span>` : h`<label class="model-choice" title="Select model">${icon('model', 16)}<span class="sr">Model profile</span><select name="model">${options(profileOptions(s), draft.model)}</select>${icon('down', 13)}</label>`}
          ${p?.id !== 'checkout' && mediaButton(s, draft.model)}
          ${canAttach(draft.preset) && h`<div class="attach-row">${attachmentButton(draft.files)}</div>`}
          ${model && p?.id !== 'checkout' ? ib('testProfile', 'Test model', 'refresh', model.id, 'test-profile') : !model && p?.id !== 'checkout' && h`<a class="link" href="#settings=models">Connect a model</a>`}
        </div>
      </div>
      <div class="operate">
        <button type="button" class="talk-key mic" data-action="call" title="Call the Director · press Escape to end" aria-label="Start voice call with the Director" aria-describedby="call-tip">
          <span class="mic-lens" data-lens>${icon('phone', 28)}</span>
          <canvas class="call-border" width="192" height="192" aria-hidden="true"></canvas>
        </button>
        <span id="call-tip" class="sr">Use your microphone. Tap the floating ribbon or press Escape to end. Open the Director panel from the menu for text and settings.</span>
        <button type="submit" id="go" title="Start assignment · ⌘ Enter"><span>Go ${icon('arrow', 18)}</span></button>
      </div>
    </div>
    <div class="form-error" role="alert"></div>
    <div class="team-bank" role="group" aria-label="Ready teams">
      ${ready.map(([id, label]) => h`<button class="station-key quick-item" data-id="${id}" type="button" data-action="choose" title="Choose ${byID(s.presets, id).name}" aria-label="${label}, ${byID(s.presets, id).name}" aria-pressed="${id === p?.id}"><span class="socket">${badgeFor(byID(s.presets, id))}</span><span>${label}</span></button>`)}
      <button class="station-key bank-more" type="button" data-action="pick" aria-pressed="${extra}" aria-label="More teams"><span class="socket"><span>${icon('grid', 20)}</span></span><span>More</span></button>
    </div>
    <div id="brief-tip"><span>${p?.summary || 'Select a team to start.'}</span></div>
  </form>`;
}
export function jobRows(s, jobs) {
  return h`<div class="rows">${jobs.map((job) => {
    const team = byID(s.presets, job.preset);
    return h`<a href="${fragment('job', job.id)}" class="jobrow">
      ${badgeFor(team)}<div class="jobname"><strong>${titleOf(job)}</strong>
      <small class="truncate">${team?.name || human(job.preset)}${job.room && byID(s.rooms, job.room)?.name && h` · ${byID(s.rooms, job.room).name}`}</small></div>
      <div class="jobstatus">${status(job.status)}${isActive(job) && h`<span class="number">${job.progress}%</span>`}</div>
      <time datetime="${job.updated}" title="${stamp(job.updated)}">${when(job.updated)}</time> ${icon('right', 15)}</a>`;
  })}</div>`;
}
export const decisionRows = (s, list) =>
  h`<div class="decision-rows">${list.map(
    (d) => h`<button type="button" class="decision-row" data-action="decision" data-id="${d.id}">
  ${icon('review', 21)}<span><strong>${d.title}</strong><small>${byID(s.jobs, d.job)?.title || byID(s.rooms, d.room)?.name || short(d.detail, 70)}</small></span>
  ${status(d.status)}${icon('right', 16)}</button>`,
  )}</div>`;
export function home(s, draft) {
  const jobs = sorted(s.jobs);
  const pending = s.decisions.filter((d) => d.status === 'pending');
  const current = jobs.filter(isActive);
  const firstJob = current.find((job) => job.status === 'running') || current[0] || jobs[0];
  const attention = pending[0];
  const preset = byID(s.presets, firstJob?.preset);
  const assigned = firstJob && s.events.filter((e) => e.job === firstJob.id).at(-1);
  return h`<div class="home">
    <h1 class="sr">Your intent, multiplied.</h1>${port(firstJob)}
    <div class="desk">
      <div id="brief-area">${composer(s, draft)}</div>
      ${!s.me?.owner && h`<p class="note">${icon('lock', 15)} Assignments stay in ${s.rooms[0]?.name || 'your paired room'}.</p>`}
      ${conflicts(s)}
      <div class="in-tray">
        ${attention && h`<button type="button" class="next-item attention" data-action="decision" data-id="${attention.id}"><span class="attention-badge">${pending.length}</span><span><small>Needs you</small><b class="truncate">${attention.title}</b></span>${icon('right', 17)}</button>`}
        ${
          firstJob
            ? h`<a class="next-item" href="${fragment('job', firstJob.id)}">${badgeFor(preset)}<span><small>${current.length ? 'In progress' : 'Latest work'} · ${when(firstJob.updated)}</small><b class="truncate">${titleOf(firstJob)}</b></span><span class="task-state">${status(firstJob.status)}${isActive(firstJob) && h`<b>${firstJob.progress}%</b>`}</span>${icon('right', 17)}</a>`
            : h`<button class="try" data-action="example"><span class="play-chip">${icon('play', 14)}</span>${byID(s.presets, 'checkout') ? 'Try the checkout rehearsal' : 'Start with a question'}</button>`
        }
        ${assigned && h`<a class="trace-link" href="${fragment('job', firstJob.id, { view: 'time', event: assigned.id })}" title="Open the latest handoff">${icon('timeline', 17)}<span class="truncate">${short(assigned.text || human(assigned.kind), 100)}</span></a>`}
      </div>
    </div>
    <div class="baseboard"><div class="host-setting">
       <button type="button" data-action="sync" title="Check connection"><i></i>${s.host || 'Office host'}</button>
       <a href="#settings=devices">Pair a device</a>
       <a href="#settings=hosting">Hosting</a>
    </div><div class="base-tools">${finishControl()}<button data-action="help" class="help" title="Keyboard shortcuts">${icon('help', 16)} Shortcuts</button></div></div>
  </div>`;
}
export function jobsScreen(s) {
  return h`${header('All work', 'Follow every assignment, including branches and paused runs.', btn('new', 'New brief', 'plus', '', 'solid'))}
  <div class="filters">${field('jobSearch', 'Search work', '', { type: 'search' })}<label class="field"><span>Status</span><select name="jobFilter">${options([['', 'Any status'], ...['running', 'queued', 'waiting', 'done', 'failed', 'paused', 'cancelled'].map((k) => [k, human(k)])], '')}</select></label></div>
  <div id="worklist">${s.jobs.length ? jobRows(s, sorted(s.jobs)) : empty('folder', 'Your work will appear here.', 'Give a team its first assignment.', btn('new', 'Write a brief', 'plus'))}</div>`;
}
export function decisionsScreen(s) {
  const list = sorted(s.decisions, 'created');
  const open = list.filter((d) => d.status === 'pending'),
    history = list.filter((d) => d.status !== 'pending');
  return h`${header('Decisions', 'Review a proposed change and the evidence behind it.')}
    ${conflicts(s)}${open.length ? decisionRows(s, open) : !Object.keys(s.edits || {}).length && empty('check', 'All caught up', 'There are no pending decisions in this office.')}
    ${history.length > 0 && h`<section><h2>History</h2>${decisionRows(s, history)}</section>`}`;
}
export function decisionDetail(s, d) {
  const j = byID(s.jobs, d.job);
  return h`<div class="stack">
     <div class="between">${status(d.status)}<small>${stamp(d.created)}</small></div>
     ${j && h`<a class="link" href="${fragment('job', j.id, { view: 'time' })}">${titleOf(j)} ${icon('arrow', 16)}</a>`}
     <p class="prose">${d.detail}</p>
     ${(d.before || d.after) && h`<div class="diff"><div><h3>Current</h3><p>${d.before || '—'}</p></div><div><h3>Proposed</h3><p>${d.after || '—'}</p></div></div>`}
     ${
       d.status === 'pending' &&
       h`<form class="stack" data-form="decide" data-id="${d.id}">${area('text', 'Your instructions (optional)', '', 'Add a note to the decision', 3, false)}
       <div class="actions end">${h`<button type="submit" name="deny" class="btn danger">Deny</button>`}${submit('Approve', 'check')}</div></form>`
     }
  </div>`;
}
export function teamRows(s, items, pick = false) {
  return h`<div class="team-rows">${items.map(
    (p) => h`<div class="team-row">
    <button class="team-info" type="button" data-action="${pick ? 'choose' : 'preset'}" data-id="${p.id}">${badgeFor(p)}<span><b>${p.name}</b>
    <span class="muted">${p.summary}</span>${access(p)}</span></button>
    <div class="actions">${pick ? ib('preset', 'Inspect ' + p.name, 'info', p.id) : h`${btn('choose', 'Use team', 'arrow', p.id)}${ib('preset', 'Review ' + p.name, 'right', p.id)}`}</div>
  </div>`,
  )}</div>`;
}
function teamPlan(p) {
  const size = p.roles.length;
  const single = size === 1;
  const crowded = size > 11;
  const points = p.roles.map((r, i) => {
    const a = (2 * Math.PI * i) / size;
    const x = single
      ? 0.5
      : size === 2
        ? i
          ? 0.76
          : 0.24
        : Number.isFinite(r.x)
          ? r.x
          : 0.5 + 0.36 * Math.sin(a);
    const y = size < 3 ? 0.47 : Number.isFinite(r.y) ? r.y : 0.5 - 0.36 * Math.cos(a);
    return { x: 9 + clamp(x, 0, 1) * 82, y: 7 + clamp(y, 0, 1) * 82 };
  });
  return h`<div class="plan-map ${single ? 'alone' : ''} ${crowded ? 'ordered' : ''}" role="group" aria-label="Team structure">
      ${
        !crowded &&
        h`<svg aria-hidden="true" class="plan-paths" viewBox="0 0 100 100" preserveAspectRatio="none">${p.edges.map(
          ([i, j]) => {
            const a = points[i - 1],
              b = points[j - 1];
            return a && b && h`<line x1="${a.x}" y1="${a.y}" x2="${b.x}" y2="${b.y}"/>`;
          },
        )}</svg>`
      }
      ${p.roles.map(
        (
          role,
          i,
        ) => h`<button type="button" data-action="rosterRole" data-id="${role.id}" data-preset="${p.id}" style="--px:${points[i].x}%;--py:${points[i].y}%" title="Inspect ${role.name}">
        ${pairMark(i, role.partners.length)}<span>${role.name}</span></button>`,
      )}
    </div>`;
}
export function rosterRole(p, r) {
  const i = p.roles.findIndex((x) => x.id === r.id);
  const adjacent = p.edges
    .filter((e) => e.includes(i + 1))
    .map((e) => p.roles[e.find((k) => k !== i + 1) - 1]?.name)
    .filter(Boolean);
  return h`<div class="stack role-file">
    ${r.partners.map(
      (a) => h`<section class="partner-sheet">
      <h3>${a.name}</h3><p>${a.mission}</p>
      <p class="note">Tools · ${a.tools?.length ? a.tools.join(', ') : 'None'}</p>
      <button class="link" data-action="agent" data-preset="${p.id}" data-id="${a.id}">Open profile ${icon('right', 14)}</button>
    </section>`,
    )}
    ${adjacent.length > 0 && h`<p class="note">Routes · ${adjacent.join(', ')}</p>`}
    ${btn('preset', 'Full team', 'team', p.id)}
  </div>`;
}
export function teams(s, selected) {
  const p = byID(s.presets, selected) || s.presets[0];
  return h`${header('Teams', '', h`${btn('import', 'Import', 'upload')}${btn('createTeam', 'New team', 'plus', '', 'solid')}`)}
    <div id="patterns"></div>
    ${
      p &&
      h`<div class="roster">
      <nav aria-label="Choose a team to inspect" class="roster-items">${s.presets.map(
        (preset) => h`<div class="team-row">
       <a href="${fragment('teams', preset.id)}" ${p.id === preset.id && h`aria-current="page"`}>${badgeFor(preset)}<b class="truncate">${preset.name}</b></a>
        ${ib('preset', 'Inspect ' + preset.name, 'info', preset.id)}
      </div>`,
      )}</nav>
      <section class="roster-preview">
        <div class="cast"><div class="between"><h2>${p.name}</h2><button class="btn use-key" data-action="choose" data-id="${p.id}">Use team ${icon('arrow', 16)}</button></div>
          <p>${p.summary}</p>
          ${teamPlan(p)}
          <div class="cast-foot"><span>${lineup(p)} · ${count(p.edges.length, 'path')}</span>
          <button class="link" data-action="preset" data-id="${p.id}">Details ${icon('right', 14)}</button></div>
        </div>
        <div class="cast-notes">
          <div><h3>Delivers</h3><p>${p.output || 'As specified in the brief'}</p></div>
          <div><h3>Access</h3><p>${p.access?.join(', ') || 'Review before starting'}</p></div>
        </div>
      </section>
    </div>`
    }
    ${
      s.agents.length > 0 &&
      h`<section class="agent-book"><details><summary>People &amp; agents <span>${s.agents.length}</span></summary>
        <div class="people">${s.agents.map((a) => h`<button class="person" data-action="agent" data-id="${a.id}">${icon('team', 17)}<span><b>${a.name}</b><small>${a.role}</small></span>${icon('right', 15)}</button>`)}</div>
    </details></section>`
    }`;
}
export function presetDetail(p) {
  return h`<div class="stack">
    <div class="between"><span>${count(p.roles.length, 'role')} · ${count(p.edges.length, 'path')}</span><small>Version ${p.version}</small></div>
    <p>${p.summary}</p>${access(p)}
    <div class="actions">${btn('choose', 'Use this team', 'arrow', p.id, 'solid')}${btn('clone', 'Duplicate', 'copy', p.id)}${btn('export', 'Export', 'download', p.id)}${p.custom && btn('editPreset', 'Edit', 'edit', p.id)}</div>
    <div class="role-list">${p.roles.map(
      (r, i) => h`<div class="role-entry">${pairMark(i, r.partners.length)}<div><h3>${r.name}</h3>
    ${r.partners.map((a) => h`<button data-action="agent" data-id="${a.id}" data-preset="${p.id}"><b>${a.name} ${icon('right', 13)}</b>${a.mission}</button>`)}
    <small>${p.edges
      .filter((e) => e.includes(i + 1))
      .map((e) => p.roles[e.find((n) => n !== i + 1) - 1]?.name)
      .filter(Boolean)
      .join(' ↔ ')}</small></div></div>`,
    )}</div>
  </div>`;
}
export function rooms(s) {
  return h`${header('Rooms', 'Choose who shares a conversation. Pass only selected context between rooms.', btn('createRoom', 'New room', 'plus', '', 'solid'))}
    ${
      s.rooms.length
        ? h`<div class="rows">${sorted(s.rooms, 'created').map(
            (
              r,
            ) => h`<a class="room-row" href="${fragment('room', r.id)}">${icon(r.kind === 'private' ? 'lock' : 'room')}
      <span><strong>${r.name}</strong><small>${human(r.kind)} · ${count(r.members.length, 'member')} · ${count(s.jobs.filter((j) => j.room === r.id).length, 'run')}</small></span>
      <time>${when(r.created)}</time>${icon('right', 16)}</a>`,
          )}</div>`
        : empty(
            'room',
            'A place to work together',
            'Create a private conversation, a shared room, a project or a standing office.',
            btn('createRoom', 'Create room', 'plus'),
          )
    }`;
}
export function roomView(s, r, j = null) {
  const jobs = sorted(s.jobs.filter((x) => x.room === r.id));
  const events = s.events.filter(
    (e) =>
      e.room === r.id &&
      (!j || e.job === j.id || !e.job) &&
      (!e.job ||
        [
          'message',
          'handoff',
          'received',
          'invite',
          'leave',
          'decision',
          'approval',
          'start',
          'complete',
          'failed',
          'return',
          'transcript',
          'reply',
          'voice.transcript',
          'voice.final',
          'voice.stale',
        ].includes(e.kind)),
  );
  const members = r.members.filter((id) => byID(s.agents, id));
  const person = (id) => displayAgent(byID(s.agents, id), id);
  return h`${!j && header(r.name, human(r.kind) + ' room · ' + count(r.members.length, 'member'), h`${btn('invite', 'Invite', 'team', r.id)}${btn('roomRun', 'Assign work', 'plus', r.id, 'solid')}`)}
   <div class="room-layout"><div class="conversation">
    <div class="messages" id="messages" role="log" aria-label="Room activity" tabindex="0">
      ${
        events.length
          ? events.map(
              (
                e,
              ) => h`<article class="message ${e.actor === 'user' ? 'mine' : ''}"><div class="message-from"><b>${person(e.actor)}</b>${e.target && h`${icon('arrow', 14)} ${person(e.target)}`}<time title="${stamp(e.at)}">${when(e.at)}</time></div>
      <p>${e.text || human(e.kind)}</p><div class="message-actions">${e.job && !j && h`<a class="link" href="${fragment('job', e.job)}">Inspect run</a>`}${ib('delegate', 'Turn message into an assignment', 'upRight', e.id)}${ib('handoff', 'Send selected context to another room', 'branch', e.id)}</div></article>`,
            )
          : empty('room', 'Start a conversation', 'Send a message or give your team a brief.')
      }</div>
    <form class="compose-message" data-form="message" data-id="${r.id}" data-job="${j?.id || ''}">
      <label class="sr" for="roomtext">Room message</label><textarea name="text" rows="2" id="roomtext" placeholder="Message the room…" required></textarea>
      <div class="between"><label><span class="sr">Recipient or delegated specialist</span><select name="target">${options([['', 'Everyone'], ...members.map((id) => [id, person(id)])], '')}</select></label>
      <div class="actions">${ib('talk', 'Talk to the Director', 'phone', r.id)}<button type="submit" class="btn solid"><span id="send-label">Send</span>${icon('send', 17)}</button></div></div>
    </form>
   </div><aside class="room-info"><h3>Members</h3>
     <div class="member-list">${r.members.map((id) => h`<span>${person(id)}</span>`)}${!r.members.length && h`<p>No other members yet.</p>`}</div>
     <div class="actions">${btn('invite', 'Invite', 'team', r.id)}${btn('handoffRoom', 'Hand off', 'branch', r.id)}</div>
     <h3>Assignments</h3>${jobs.map((x) => h`<a href="${fragment('job', x.id)}" class="room-job">${titleOf(x)} ${status(x.status)}</a>`)}${btn('roomRun', 'New assignment', 'plus', r.id)}
   </aside></div>`;
}
export function schedules(s) {
  return h`${header('Schedules', 'Run work on a schedule, or wake a team when something changes.', btn('schedule', 'New schedule', 'plus', '', 'solid'))}
    ${
      s.schedules.length
        ? h`<div class="rows">${s.schedules.map(
            (sc) => h`<div class="schedule-row">${icon('calendar', 21)}<div>
      <b>${sc.name}</b>${status(sc.paused ? 'paused' : 'enabled')}
      <p>${sc.brief}</p><small>${sc.sourceJob
        ? timing(sc)
        : h`${sc.trigger || 'Timed'} · ${sc.zone} · ${sc.at ? stamp(sc.at) : 'On trigger'}${sc.interval ? ' · every ' + sc.interval + 's' : ''}`}</small>
      ${sc.sourceJob && h`<div class="repeat-links">
        <a class="link" href="${fragment('job', sc.sourceJob, { view: 'output' })}">Original work</a>
        <a class="link" href="${fragment('room', sc.room)}">${byID(s.rooms, sc.room)?.name || 'Room'}</a>
        ${sc.lastJob && h`<a class="link" href="${fragment('job', sc.lastJob)}">Latest run</a>`}
      </div>`}</div>
      <div class="actions">${!sc.paused && btn('wake', 'Run now', 'play', sc.id)}${ib('toggleSchedule', sc.paused ? 'Resume' : 'Pause', sc.paused ? 'clock' : 'pause', sc.id)}${ib('schedule', 'Edit', 'edit', sc.id)}</div>
    </div>`,
          )}</div>`
        : empty(
            'clock',
            'Let your team pick up a task',
            'Schedule a brief or create an event trigger.',
            btn('schedule', 'Schedule work', 'calendar'),
          )
    }
    <section><h2>Wake history</h2>${traceFeed(
      s,
      s.events.filter((e) => ['wake', 'schedule'].includes(e.kind)),
      false,
    )}</section>`;
}

export function personalResult(job, team) {
  return Boolean(job?.status === 'done' && job.result?.trim() && ['director', 'solo'].includes(job.preset) &&
    team?.roles?.flatMap((role) => role.partners || []).length === 1);
}

function answerPanel(s, job) {
  return h`<section class="personal-answer">
    <div class="between"><h2>Your answer</h2>${btn('copyResult', 'Copy', 'copy', job.id)}</div>
    <div class="prose" id="personal-result">${job.result}</div>
    <div class="answer-links">
      <a href="${fragment('job', job.id, { view: 'team' })}" class="link">${icon('graph', 16)} How it happened</a>
      ${byID(s.rooms, job.room) && h`<a href="${fragment('room', job.room)}" class="link">${icon('room', 16)} Open room</a>`}
    </div>
    ${job.artifacts?.length > 0 && h`<details class="advanced"><summary>${count(job.artifacts.length, 'file')}</summary>
      <div class="filelist">${job.artifacts.map(artifact)}</div></details>`}
    <details class="advanced"><summary>Work details</summary>
      <div class="stack">${executionDetails(s, job)}
        <small>${stamp(job.updated)} · ${job.spent?.toLocaleString() || 0} tokens</small>
        ${btn('saveTeam', 'Use this team', 'team', job.id)}
      </div>
    </details>
  </section>`;
}

export function jobView(s, j, view, playback, answer = false) {
  const profile = byID(s.profiles, j.model),
    r = byID(s.rooms, j.room);
  const decisions = s.decisions.filter((d) => d.job === j.id && d.status === 'pending');
  const completed = s.jobs.filter((x) => x.preset === j.preset && x.status === 'done');
  const stage = answer ? 'output' : ['team', 'time', 'together', 'room', 'output'].includes(view) ? view : 'team';
  const controls = h`<div class="actions">
    ${isActive(j) && j.status !== 'waiting' && ib(j.status === 'paused' ? 'resume' : 'pause', j.status === 'paused' ? 'Resume' : 'Pause', j.status === 'paused' ? 'play' : 'pause', j.id, 'outline')}
    ${['failed', 'cancelled'].includes(j.status) && btn('retry', 'Retry', 'refresh', j.id)}
    ${['done', 'cancelled'].includes(j.status) ? btn('branch', 'Branch', 'branch', j.id) : btn('revise', 'Revise', 'edit', j.id)}
    ${repeatable(s, j) && btn('repeat', s.schedules.some((x) => x.sourceJob === j.id) ? 'Manage schedule' : 'Keep doing this', 'calendar', j.id)}
    ${ib('talk', 'Talk to the Director', 'phone', j.room, 'mic')}
    ${ib('jobTools', 'More actions', 'cog', j.id, 'outline')}
  </div>`;
  const tabs = [
    ['team', 'Team', 'graph'],
    ['time', 'Time', 'timeline'],
    ['together', 'Together', 'grid'],
    ['room', 'Room', 'room'],
    ['output', 'Output', 'file'],
  ];
  const branch = byID(s.jobs, j.parent);
  const wake = s.me.owner && s.events.find((event) => event.job === j.id && event.kind === 'wake' && event.cause);
  const contact = wake && byID(s.events, wake.cause);
  return h`<div class="job${answer ? ' personal-job' : ''}" data-stage="${stage}">
    <div class="between job-title"><h1>${titleOf(j)}</h1>${controls}</div>
    <div class="job-meta"><div class="outcome">${status(j.status)}<span class="progress-mini"><progress max="100" value="${clamp(j.progress, 0, 100)}" aria-label="Run progress"></progress> <span class="number">${j.progress}%</span></span></div><span id="reviewing" hidden></span>
      ${btn('brief', 'Brief · v' + j.revision, 'file', j.id, 'linkish')}${j.preset !== 'checkout' && (['done', 'cancelled'].includes(j.status) ? h`<span>${profile?.name || j.model}</span>` : btn('switch', profile?.name || j.model || 'Model', 'swap', j.id, 'linkish'))}
      ${contact?.kind === 'contact.verified' && contact.room === j.room && contact.cause &&
        h`<a class="link" href="${fragment('settings', 'contacts', { receipt: contact.cause })}">${icon('room', 15)} Review private message</a>`}
      ${j.source?.startsWith('schedule/') && h`<a class="link" href="#schedules">${icon('calendar', 15)} Schedules</a>`}
      ${branch && h`<a class="link" href="${fragment('job', branch.id)}">${icon('branch', 15)} Parent run</a>`}
    </div>
    ${conflicts(s, j.id)}${decisions.length > 0 && decisionRows(s, decisions)}
    ${!answer && h`<div class="worknav"><nav class="tabs" aria-label="Run views">${tabs.map(([id, label, ic]) => h`<a class="show-${id}" href="${fragment('job', j.id, { view: id })}" ${stage === id && h`aria-current="page"`}>${icon(ic, 17)} ${label}${id === 'output' && j.artifacts?.length > 0 && h`<small>${j.artifacts.length}</small>`}</a>`)}</nav>
      ${btn('saveTeam', 'Use this team', 'team', j.id, 'linkish')}</div>`}
    <div id="runpanel">${answer ? answerPanel(s, j) : stage === 'room' ? (r ? roomView(s, r, j) : empty('room', 'Room unavailable', 'Check this device’s permissions.')) : stage === 'output' ? output(s, j, completed) : tracePanel(s, j, stage, playback)}</div>
  </div>`;
}
function output(s, j, completed) {
  const checkpoints = s.events.filter(
    (e) =>
      e.job === j.id &&
      ['checkpoint', 'failed', 'return', 'decision', 'approval', 'complete', 'artifact'].includes(e.kind),
  );
  const failures = checkpoints.filter((e) => e.kind === 'failed' || e.kind === 'return');
  return h`<div class="results"><div class="stack">
    <h2>${j.status === 'done' ? 'Result' : 'Working result'}</h2>
    <div class="prose result">${j.result || (j.status === 'failed' ? 'Inspect the failure in the ledger.' : 'No output has been recorded yet.')}</div>
    ${j.artifacts?.length > 0 && h`<h3>Files</h3><div class="filelist">${j.artifacts.map(artifact)}</div>`}
    ${completed.length > 0 && h`<div class="prompt-box"><h3>Work with this team again</h3><p>${count(completed.length, 'completed assignment')} with this team. Save its roles and routes without bringing along the brief or files.</p>${btn('saveTeam', 'Use this team', 'team', j.id, 'solid')}</div>`}
  </div>
  <aside class="stack">${executionDetails(s, j)}<h3>Run details</h3><dl class="facts">
    <dt>Started</dt><dd>${stamp(j.created)}</dd><dt>Updated</dt><dd>${stamp(j.updated)}</dd>
    <dt>Owner</dt><dd>${j.owner || '—'}</dd>
    <dt>Tokens</dt><dd>${j.spent?.toLocaleString() ?? 'Unknown'}${j.budget > 0 && h` / ${j.budget.toLocaleString()}`}</dd>
    <dt>Estimated cost</dt><dd>${j.estimate > 0 ? '$' + j.estimate.toFixed(5) : byID(s.profiles, j.model)?.local ? 'Local' : 'Unknown'}</dd>
    <dt>Corrections</dt><dd>${failures.length}</dd></dl><h3>Evidence &amp; checkpoints</h3>${traceFeed(s, checkpoints)}</aside></div>`;
}
export function roleDetail(s, j, role, through) {
  const ids = [role.id, ...role.partners.map((a) => a.id)];
  const history = s.events.filter(
    (e) =>
      e.job === j.id && (!through || e.seq <= through.seq) && (ids.includes(e.actor) || ids.includes(e.target)),
  );
  const last = history.at(-1);
  const costs = history.filter((e) => ids.includes(e.actor) && e.cost != null).map((e) => Number(e.cost));
  return h`<div class="stack">
    ${through && h`<small>Through ${stamp(through.at)} · ${through.progress}%</small>`}
    ${last ? h`<p class="prose">${last.text}</p>` : h`<p>No work recorded for this role at this point.</p>`}
    ${last?.target && h`<p>Latest handoff · ${displayAgent(byID(s.agents, last.target), last.target)}</p>`}
    ${role.partners.map((p) => {
      const a = p;
      return h`<div class="prompt-box"><div class="between"><b>${a.name}</b>${btn('agent', 'Permissions', 'shield', a.id, 'linkish')}</div><p>${a.mission}</p><small>${a.tools?.join(' · ') || 'No tools'}</small></div>`;
    })}
    <dl class="facts"><dt>Tokens used</dt><dd>${history.some((e) => ids.includes(e.actor) && e.tokens != null) ? history.reduce((n, e) => n + (ids.includes(e.actor) ? e.tokens || 0 : 0), 0) : 'Unreported'}</dd><dt>Recorded costs</dt><dd>${costs.length ? '$' + costs.reduce((a, b) => a + b, 0).toFixed(5) : 'No price recorded'}</dd></dl>
    <div class="filelist">${history
      .filter((e) => e.artifact)
      .map((e) => byID(j.artifacts, e.artifact))
      .filter(Boolean)
      .map(artifact)}</div>
    ${traceFeed(s, history)}
  </div>`;
}
export function jobActions(s, j) {
  return h`<div class="stack">${executionDetails(s, j)}<div class="action-grid">
   ${btn('brief', 'Inspect brief', 'file', j.id)} ${!['done', 'cancelled'].includes(j.status) && btn('switch', 'Switch model', 'swap', j.id)}
   ${s.me?.owner && j.preset !== 'checkout' && ['running', 'paused', 'queued', 'failed'].includes(j.status) && btn('reassign', 'Switch agent', 'team', j.id)}
   ${j.parent && j.status === 'done' && s.me?.owner && btn('adoption', 'Compare with parent', 'branch', j.id)}
   ${btn('branch', 'Branch run', 'branch', j.id)} ${btn('scheduleJob', 'Schedule', 'calendar', j.id)}
   ${['queued', 'running', 'paused'].includes(j.status) && btn('challenge', 'Challenge goal', 'review', j.id)} ${btn('saveTeam', 'Save team', 'team', j.id)} ${btn('handoffRoom', 'Hand off', 'arrow', j.room)}
   ${isActive(j) && btn('cancel', 'Cancel run', 'stop', j.id, 'danger')}
  </div></div>`;
}

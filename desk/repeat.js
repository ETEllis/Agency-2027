import { $, h, byID, count, field, area, select, checkbox, submit, stamp, short, fragment } from './ui.js';

const times = new Map([
  ['once', 0],
  ['hourly', 3600],
  ['daily', 86400],
  ['weekly', 604800],
]);
const choices = [
  ['manual', 'Only when I ask'],
  ['daily', 'Every day'],
  ['weekly', 'Every week'],
  ['hourly', 'Every hour'],
  ['once', 'Once at a time I choose'],
  ['message', 'When someone posts in this room'],
  ['received', 'When a handoff arrives here'],
  ['context', 'When a message or handoff arrives'],
  ['inbound', 'When a verified channel reaches this team'],
  ['complete', 'When other work finishes in this room'],
  ['failed', 'When other work fails in this room'],
  ['approval', 'When a decision is made in this room'],
  ['evidence', 'When new evidence arrives in this room'],
];
const label = (key) => choices.find(([id]) => id === key)?.[1] || key;

export function repeatable(s, job) {
  return Boolean(
    s.me.owner &&
    job?.status === 'done' &&
    job.revision > 0 &&
    !job.guestOnly &&
    !job.transferTo &&
    !job.transferID &&
    !s.edits?.[job.id] &&
    !job.source?.startsWith('schedule/') &&
    (!job.home || !s.node || job.home === s.node) &&
    byID(s.rooms, job.room),
  );
}

export function timing(schedule) {
  if (schedule.parent) return 'After its parent schedule';
  const when = schedule.trigger
    ? label(schedule.trigger)
    : label([...times].find(([, seconds]) => seconds === schedule.interval)?.[0]);
  const frequency = when || (schedule.interval ? 'Every ' + schedule.interval / 60 + ' minutes' : 'Once');
  return frequency + (schedule.at ? ' · ' + stamp(schedule.at) : '');
}

function mode(schedule) {
  if (!schedule) return 'manual';
  if (schedule.parent || (schedule.trigger && (schedule.interval || schedule.at))) return 'custom';
  return schedule.trigger || [...times].find(([, seconds]) => seconds === schedule.interval)?.[0] || 'custom';
}

function teamProfiles(s, team, model) {
  const agents = team.roles.flatMap((role) => role.partners);
  const ids = [...new Set([model, ...agents.map((agent) => agent.model)].filter(Boolean))];
  return ids.map((id) => byID(s.profiles, id));
}

export function repeatForm(s, job, team, dates) {
  const old = s.schedules.find((item) => item.sourceJob === job.id);
  const room = byID(s.rooms, job.room);
  const zone = old?.zone || dates.zoneDefault();
  const tomorrow = new Date(Date.now() + 86400000);
  const start = old?.at
    ? dates.timeAt(new Date(old.at), zone)
    : dates.timeAt(tomorrow, zone).slice(0, 11) + '09:00';
  const people = team.roles.flatMap((r) => r.partners);
  const names = people.length === 1 ? people[0].name : team.name;
  const schedules = mode(old) === 'custom' ? [['custom', timing(old)], ...choices] : choices;
  const profiles = teamProfiles(s, team, job.model);
  const paid = profiles.some((p) => p && (!p.local || p.inputPrice || p.outputPrice));
  return h`<form class="stack repeat-work" data-form="repeat" data-id="${job.id}" data-version="${job.revision}"
      data-schedule="${old?.id || ''}">
    <div class="repeat-summary">
      <strong>${names} · ${room.name}</strong>
      <p>${
        job.preset === 'checkout'
          ? 'This repeats the local checkout rehearsal. No purchase is made.'
          : 'Each run keeps the same permissions and can use the original files and most recent work.'
      } Pause future runs in Schedules.</p>
    </div>
    ${area('brief', 'What should they keep doing?', old?.brief || job.brief, '', 3)}
    ${select('frequency', 'When', schedules, mode(old))}
    <div class="repeat-time" hidden>
      ${field('at', 'First run', start, { type: 'datetime-local', hint: zone.replaceAll('_', ' ') })}
    </div>
    <details class="advanced"><summary>Original work and access · ${count(job.artifacts?.length || 0, 'file')}</summary>
      <div class="stack">
        ${field('name', 'Schedule name', old?.name || job.title || short(job.brief, 64))}
        <p>${profiles.map((p) => p?.name || 'Unavailable model').join(' · ')}
          ${job.budget > 0 && ' · ' + job.budget.toLocaleString() + ' tokens per run'}</p>
        ${people.map((person) => h`<small><strong>${person.name}</strong> · ${person.tools?.join(', ') || 'No tools'}</small>`)}
        <a class="link" href="${fragment('job', job.id, { view: 'output' })}">Review the original result and files</a>
        <div class="cols">
          ${field('quietStart', 'Quiet from', old?.quietStart, { type: 'time' })}
          ${field('quietEnd', 'Until', old?.quietEnd, { type: 'time' })}
        </div>
      </div>
    </details>
    ${paid && h`<p class="note">This work uses a hosted or metered model. Each run can use credits or incur charges.</p>`}
    <div class="repeat-options">${checkbox('paused', 'Save paused', old?.paused)}</div>
    <small id="repeat-note" role="status"></small>
    ${submit('Save schedule', 'calendar')}
  </form>`;
}

export function prepareRepeat(form) {
  const { frequency, at, paused } = form.elements;
  const update = () => {
    const timed = times.has(frequency.value);
    $('.repeat-time', form).hidden = !timed;
    at.disabled = !timed;
    at.required = timed;
    $('#repeat-note', form).textContent = paused.checked
      ? 'This will stay paused until you enable it.'
      : frequency.value === 'inbound'
        ? 'An email, text or call starts your instructions for this team in this room. The sender and message stay private in Contact Desk.'
      : frequency.value === 'manual'
        ? 'You decide when to run it from Schedules.'
        : 'You’ll review automatic runs before they start.';
  };
  frequency.onchange = paused.onchange = update;
  update();
}

export function repeatData(s, form, dates) {
  const job = byID(s.jobs, form.dataset.id);
  const old = s.schedules.find((item) => item.sourceJob === job?.id);
  if (
    !repeatable(s, job) ||
    job.revision !== Number(form.dataset.version) ||
    (old?.id || '') !== form.dataset.schedule
  )
    throw new Error('This work changed. Reopen it to review the current version.');
  const v = Object.fromEntries(new FormData(form));
  const brief = v.brief.trim();
  if (!brief || new TextEncoder().encode(brief).length > 64000)
    throw new Error('Enter a brief of up to 64,000 bytes.');
  if (Boolean(v.quietStart) !== Boolean(v.quietEnd))
    throw new Error('Choose both quiet hours or clear both.');
  const zone = old?.zone || dates.zoneDefault();
  const schedule = {
    id: old?.id || '',
    sourceJob: job.id,
    sourceVersion: job.revision,
    name: v.name.trim() || job.title || short(brief, 64),
    brief,
    room: job.room,
    preset: job.preset,
    model: job.model,
    budget: job.budget || 0,
    quietStart: v.quietStart,
    quietEnd: v.quietEnd,
    notify: old?.notify || '',
    paused: Boolean(v.paused),
    zone,
  };
  if (v.frequency === 'custom' && old) {
    const { parent, trigger, interval, at } = old;
    Object.assign(schedule, { parent, trigger, interval, at });
  } else if (times.has(v.frequency)) {
    const at = dates.instant(v.at, zone);
    if (!v.paused && Date.parse(at) <= Date.now()) throw new Error('Choose a first run in the future.');
    Object.assign(schedule, { trigger: '', interval: times.get(v.frequency), at });
  } else {
    if (!choices.some(([id]) => id === v.frequency)) throw new Error('Choose when this should run.');
    Object.assign(schedule, { trigger: v.frequency, interval: 0, at: '' });
  }
  return schedule;
}

// Review the whole original roster, including agents with separate model
// choices. A single local default can still have a metered specialist.
export async function approveRepeat(api, schedule, team, automatic) {
  const s = api.current();
  const profiles = teamProfiles(s, team, schedule.model);
  if (profiles.some((p) => !p || (!p.ready && schedule.preset !== 'checkout')))
    throw new Error('Check the original model connection before enabling this work.');
  if (s.localOnly && profiles.some((p) => !p.local))
    throw new Error('This team uses an online model. Online services are off.');
  const paid = profiles.filter((p) => !p.local || p.inputPrice || p.outputPrice);
  if (!automatic && !paid.length) return true;
  const room = byID(s.rooms, schedule.room);
  const prompt = automatic ? timing(schedule) + ' in ' + room.name + '. ' : '';
  const cost = paid.length
    ? 'Each run can share the brief and approved context with ' +
      paid.map((p) => p.name + (p.baseURL ? ' (' + p.baseURL + ')' : '')).join(', ') +
      ' and may incur charges.'
    : 'The team will use its local models.';
  return api.confirmAction(
    automatic ? 'Allow automatic runs?' : 'Run this assignment?',
    prompt + cost + (automatic ? ' You can pause future runs in Schedules.' : ''),
    automatic ? 'Allow automatic runs' : 'Run once',
  );
}

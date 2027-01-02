import {
  h,
  icon,
  btn,
  ib,
  byID,
  options,
  stamp,
  human,
  fragment,
  count,
  short,
  empty,
  displayAgent,
  artifact,
  clamp,
} from './ui.js';

// Each identity is a pair of actual cut surfaces. The outlines, internal
// seam and reflections survive at the 24px size used in the brief picker.
// Pairs are ordered like the ten-role studio, then recycled for custom teams.
const lenses = [
  [
    // Director — a clear dome and a slightly recessed silver counterweight
    'M28 3C12 5 3 18 3 32C3 48 13 59 28 61Q31 61 31 56V8Q31 3 28 3Z',
    'M37 5C52 7 61 17 61 31C61 46 51 57 37 59Q34 59 34 55V10Q34 5 37 5Z',
  ],
  [
    // Scout — oblique sails
    'M37 3C19 1 8 10 4 27C1 37 5 47 16 54Q19 56 21 51L40 7Q42 3 37 3Z',
    'M47 8C59 15 65 29 58 43C53 56 39 62 24 60Q21 59 23 55L43 11Q44 7 47 8Z',
  ],
  [
    // Architect — a double ogee
    'M19 6C11 9 4 18 3 29C2 46 14 59 27 60C17 49 19 41 28 33C38 24 32 13 24 7Q21 5 19 6Z',
    'M30 4C46 1 61 14 61 30C61 47 50 60 36 61C23 60 18 47 31 35C44 23 37 13 30 4Z',
  ],
  [
    // Maker — a wing folded against a ground facet
    'M32 3C16 3 4 15 4 33C4 48 16 59 34 60Q41 60 37 55L24 39Q19 32 23 25L35 7Q38 3 32 3Z',
    'M43 7Q46 6 50 11L59 22Q64 30 60 38L50 53Q47 57 43 54L29 38Q24 32 28 26Z',
  ],
  [
    // Challenger — two halves of a broken bolt
    'M34 4Q39 4 36 9L20 34H32L19 55Q18 58 14 56C1 46-1 26 10 13Q18 4 34 4Z',
    'M45 8C62 15 66 37 54 51Q45 62 25 60Q21 60 24 55L40 30H28L41 10Q43 7 45 8Z',
  ],
  [
    // Integrator — opposing nested chevrons
    'M28 4C14 6 4 15 3 29Q1 48 19 58L32 45Q35 42 32 39L19 26Q16 23 19 19L30 7Q32 3 28 4Z',
    'M38 4Q54 5 60 23C65 39 56 56 39 60Q33 62 25 60L38 46Q42 42 38 37L25 24Q23 22 25 19Z',
  ],
  [
    // Operator — a rising stair with a rounded heel
    'M36 4H29C13 4 4 16 4 34Q4 48 15 55Q18 57 18 52V36H27V22H36Z',
    'M42 7C55 10 61 21 61 34C61 51 47 61 31 61Q23 61 23 56V41H32V27H41V8Z',
  ],
  [
    // Editor — two offset folios
    'M23 6C9 10 2 22 4 39Q7 55 26 60H39V43H29V28H23Z',
    'M28 3H38C52 5 61 16 61 33Q61 49 44 56V38H34V23H28Z',
  ],
  [
    // Rehearsal — a projecting stage between two tiers
    'M26 5C11 5 3 19 3 33C3 50 14 59 24 59Q28 59 28 55V40H39V24H29V9Q29 5 26 5Z',
    'M34 3Q51 5 58 18C67 39 54 59 33 61V45H44V19H34Z',
  ],
  [
    // Publisher — an inset corner cut through a broad polished seal
    'M31 4C15 4 4 16 4 31Q4 48 20 56Q23 58 23 54V32Q23 28 27 28H42V5Z',
    'M48 8Q61 15 61 34C61 48 50 60 34 60H28V37Q28 33 32 33H47V9Z',
  ],
];

let opticalID = 0;
const serial = () => 'agency-lens-' + (++opticalID).toString(36) + '-';
const tone = (i) => 'hue-' + (((i % lenses.length) + lenses.length) % lenses.length);
const paint = (id) => 'url(#' + id + ')';

export function pairMark(index, n = 2, active = -1) {
  const i = Math.abs(Math.trunc(index)) % lenses.length;
  const id = serial();
  const [left, right] = lenses[i];
  return h`<svg class="pair-mark ${tone(i)} side-${active} ${n === 1 ? 'single' : ''}" viewBox="0 0 64 64" aria-hidden="true" focusable="false">
    <defs>
      <linearGradient id="${id}a" x1="0" y1="0" x2=".65" y2="1">
        <stop stop-color="var(--pearl)"/><stop offset=".24" stop-color="var(--fire)"/>
        <stop offset=".68" stop-color="var(--body)"/><stop offset=".91" stop-color="var(--pool)"/>
        <stop offset="1" stop-color="var(--fire)"/>
      </linearGradient>
      <linearGradient id="${id}b" x1=".8" y1="0" x2=".18" y2="1">
        <stop stop-color="#fffefc"/><stop offset=".29" stop-color="var(--pearl)"/>
        <stop offset=".66" stop-color="var(--fire)"/><stop offset=".92" stop-color="var(--body)"/>
        <stop offset="1" stop-color="var(--pearl)"/>
      </linearGradient>
      <linearGradient id="${id}rim" x1=".05" y1="0" x2=".7" y2=".95">
        <stop stop-color="#fff"/><stop offset=".33" stop-color="#ffffff" stop-opacity=".43"/>
        <stop offset=".6" stop-color="var(--pool)" stop-opacity=".56"/><stop offset="1" stop-color="var(--pearl)"/>
      </linearGradient>
      <radialGradient id="${id}glow" cx=".52" cy=".26" fx=".49" fy=".17" r=".75">
        <stop stop-color="#fff" stop-opacity=".76"/><stop offset=".29" stop-color="#fff" stop-opacity=".18"/>
        <stop offset=".55" stop-color="var(--pool)" stop-opacity=".1"/>
        <stop offset=".86" stop-color="var(--pool)" stop-opacity=".37"/>
        <stop offset="1" stop-color="#fff" stop-opacity=".39"/>
      </radialGradient>
      <clipPath id="${id}cut"><path d="${left}"/><path d="${right}"/></clipPath>
    </defs>
    ${[left, right].map(
      (d, k) => h`<g class="${k === 0 ? 'first' : 'second'} bead">
      <path d="${d}" transform="translate(0 1.65)" fill="var(--pool)" stroke="#041116" stroke-opacity=".42" stroke-width="1.7"/>
      <path d="${d}" fill="${paint(id + (k === 0 ? 'a' : 'b'))}" stroke="${paint(id + 'rim')}" stroke-width="1.25" stroke-linejoin="round"/>
      <path d="${d}" fill="${paint(id + 'glow')}" stroke-linecap="round" stroke="#fff" stroke-width="1.4" stroke-opacity=".72" pathLength="100" stroke-dasharray="14 86" stroke-dashoffset="-5"/>
    </g>`,
    )}
    <g clip-path="${paint(id + 'cut')}" class="fire-polish">
      <path d="M1 27Q10 2 34 1T63 19Q44 11 28 25T1 27" fill="#fff" opacity=".2"/>
      <path d="M6 29Q12 7 31 7C17 9 12 19 6 29M33 7Q54 6 58 24Q49 11 33 7Z" fill="#fff" opacity=".94"/>
      <path d="M10 39Q23 67 55 41Q40 63 22 55Q13 51 10 39Z" fill="var(--pearl)" opacity=".5"/>
      <path d="M46 51Q55 46 58 34" stroke="#fff" opacity=".64" stroke-width="1.45" stroke-linecap="round" fill="none"/>
      <ellipse cx="16" cy="13" rx="3.4" ry="1.65" transform="rotate(-36 16 13)" fill="white"/>
    </g>
  </svg>`;
}
export const traceKey = (events, cursor) =>
  cursor == null ? events.length - 1 : clamp(cursor, 0, events.length - 1);
const interrupted = (e) =>
  ['return', 'failed', 'conflict', 'reject', 'denial', 'error', 'rollback', 'denied'].includes(e?.kind);
const verified = (e) =>
  ['complete', 'approved', 'passed', 'verified', 'approval'].includes(e?.kind) &&
  !/denied|declined/i.test(e?.text);
const messageColor = (e) =>
  interrupted(e)
    ? 'bad'
    : verified(e)
      ? 'good'
      : ['decision', 'pause', 'blocked'].includes(e?.kind)
        ? 'decision'
        : '';
const participant = (s, id) => displayAgent(byID(s.agents, id), id);
const eventDate = (e) =>
  new Date(e.at).toLocaleTimeString([], {
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hour12: false,
  });
export const participants = (s, e) =>
  h`${participant(s, e.actor)}${e.target && h` ${icon('arrow', 13)} ${participant(s, e.target)}`}`;
const identities = (agent) => [agent.id, ...(agent.aliases || [])];
function indexRoles(roles) {
  const rolesByName = new Map();
  roles.forEach((role, index) => {
    rolesByName.set(role.id, index);
    role.partners.forEach((agent) => identities(agent).forEach((name) => rolesByName.set(name, index)));
  });
  return rolesByName;
}
function orderedRoles(p) {
  const flat = p.roles.every((r) => r.y === p.roles[0].y);
  const many = p.roles.length > 10;
  const width = flat ? Math.max(480, p.roles.length * 146) : many ? 950 : 720;
  const height = flat ? 300 : many ? 800 : 564;
  const margin = flat ? 84 : 58;
  return {
    width,
    height,
    flat,
    many,
    roles: p.roles.map((r, i) => ({
      ...r,
      i,
      cx: margin + (width - 2 * margin) * r.x,
      cy: 34 + (height - 95) * r.y,
    })),
  };
}
const line = (a, b) => h`<line x1="${a.cx}" y1="${a.cy}" x2="${b.cx}" y2="${b.cy}" pathLength="100"/>`;

// A selected handoff has a fixed directional notch. A single light packet travels
// from sender to receiver on playback or when a new live exchange arrives.
function handoff(start, end, event, moving) {
  const id = serial();
  const x = start.cx + (end.cx - start.cx) * 0.57;
  const y = start.cy + (end.cy - start.cy) * 0.57;
  const angle = (Math.atan2(end.cy - start.cy, end.cx - start.cx) * 180) / Math.PI;
  return h`<g class="exchange ${moving ? 'moving' : ''} ${messageColor(event)}">
    <defs>
      <linearGradient id="${id}" gradientUnits="userSpaceOnUse" x1="${start.cx}" y1="${start.cy}" x2="${end.cx}" y2="${end.cy}">
        <stop stop-color="var(--signal)" stop-opacity=".55"/>
        <stop offset=".55" stop-color="var(--signal)"/>
        <stop offset=".86" stop-color="var(--signal)"/><stop offset="1" stop-color="#fff"/>
      </linearGradient>
    </defs>
    <g class="light-spill">${line(start, end)}</g>
    <g class="fiber" stroke="${paint(id)}">${line(start, end)}</g>
    <path class="direction" transform="translate(${x} ${y}) rotate(${angle})" d="M-8 -5 Q-7 -6 -5 -5 L1 0 L-5 5 Q-7 6 -8 5 L-3 0Z M-1 -5 Q0 -6 2 -5 L8 0 L2 5 Q0 6 -1 5 L4 0Z"/>
    ${moving && h`<g class="packet">${line(start, end)}</g>`}
  </g>`;
}
function meter(events, idx) {
  const current = events[idx];
  if (!current) return null;
  const previous = events[idx - 1]?.progress;
  const wentBack = current.progress < previous;
  return h`<div class="graph-meter ${wentBack ? 'reversal' : ''}" aria-hidden="true">
    <span>Progress</span>
    <b>${current.progress}<small>%</small></b>
    ${wentBack && h`<small>↓ from ${previous}%</small>`}
  </div>`;
}
export function graph(p, events, idx, live, showMeter = true) {
  if (!p?.roles?.length) return empty('team', 'No team layout', 'The ledger is still available for this run.');
  const { width, height, roles, flat, many } = orderedRoles(p);
  const event = events[idx];
  const names = indexRoles(roles);
  const from = names.get(event?.actor),
    to = names.get(event?.target);
  const route = from != null && to != null && from !== to;
  const seen = new Set(),
    used = new Set();
  const linkKey = (a, b) => Math.min(a, b) + ':' + Math.max(a, b);
  for (let k = 0; k <= idx; k++) {
    const a = names.get(events[k].actor),
      b = names.get(events[k].target);
    if (a != null) seen.add(a);
    if (b != null) seen.add(b);
    if (a != null && b != null) used.add(linkKey(a, b));
  }
  const edges = p.edges.map(([n, m]) => {
    const a = roles[n - 1],
      b = roles[m - 1];
    if (!a || !b) return null;
    return h`<line class="${used.has(linkKey(a.i, b.i)) ? 'traveled' : 'quiet'}" x1="${a.cx}" y1="${a.cy}" x2="${b.cx}" y2="${b.cy}"/>`;
  });
  const labels = roles.map((r) => {
    const current = r.i === from || r.i === to;
    const active = r.partners.findIndex((a) =>
      identities(a).some((id) => id === event?.actor || id === event?.target),
    );
    const detail = current ? human(event.kind) : seen.has(r.i) ? 'Participated' : 'Quiet';
    const both = r.partners.map((a) => a.name).join(' / ');
    return h`<button type="button" data-action="role" data-id="${r.id}"
      class="node ${tone(r.i)} ${current ? 'current' : ''} ${seen.has(r.i) ? 'seen' : ''} ${current ? messageColor(event) : ''} ${current && live ? 'moving' : ''}"
      title="${r.name} · ${detail} · ${both}" aria-label="${r.name}, ${detail}, ${both}"
      style="left:${(r.cx / width) * 100}%;top:${(r.cy / height) * 100}%">
       <span class="disc">${pairMark(r.i, r.partners.length, active)}</span>
       <span class="nodelabel">${r.name}</span>
      </button>`;
  });
  return h`<div class="graph ${flat ? 'flat' : ''} ${many ? 'dense' : ''} ${roles.length === 1 ? 'direct' : ''}"
    id="network" role="region" tabindex="0" data-width="${width}" data-height="${height}"
    aria-label="Team map. Use arrow keys to pan, plus and minus to zoom. Select a role for details.">
    <div class="map-paper"><div class="map-layer">
      <svg viewBox="0 0 ${width} ${height}" preserveAspectRatio="none" aria-hidden="true" class="edges">
        ${edges}
        ${route && handoff(roles[from], roles[to], event, live)}
      </svg>
      ${labels}
    </div></div>
    ${showMeter && meter(events, idx)}
    <div class="maptools" role="group" aria-label="Adjust team map">
      ${ib('zoomOut', 'Zoom out', 'minus')}${ib('fit', 'Fit team', 'expand')}${ib('zoomIn', 'Zoom in', 'plus')}
      ${ib('listRoles', 'Team as a list', 'list')}
    </div>
  </div>`;
}
const quantize = (n) => Math.round(n * 100) / 100;

// Each column is one receipt in ledger order. Two continuous strands cross in
// the interval before a change of partner. Neither idle span has a pulse.
function strand(row, lane, center, xAt, pitch, step, width, cursor) {
  const rests = [[], []],
    pulses = [];
  let start = 0,
    direction = -1,
    actor = null;
  const baseline = 1.55;
  const silence = (to, after) => {
    const gap = to - start;
    if (gap <= 0) return;
    const lift = quantize(Math.min(4.4, baseline + gap * 0.03));
    for (let k = 0; k < 2; k++) {
      const before = k === 0 ? direction : -direction,
        next = k === 0 ? after : -after;
      const cx = quantize(gap * 0.38);
      rests[k].push(
        `M${start} ${center + before * baseline} C${start + cx} ${quantize(center + before * lift)} ${to - cx} ${quantize(center + next * lift)} ${to} ${center + next * baseline}`,
      );
    }
  };
  for (const { i, e, id, source } of lane) {
    const pos = xAt(i);
    const partner = row.partners.findIndex((a) => identities(a).includes(id));
    const changed = partner >= 0 && actor !== null && actor !== partner;
    const after = changed ? -direction : direction;
    if (partner >= 0) actor = partner;
    const half = quantize(Math.min(step * 0.445, 17));
    silence(quantize(pos - half), after);
    direction = after;
    const high = quantize(pitch * (source ? 0.266 : 0.155));
    // The two partners part around a single lens. Its shoulder leans
    // into a send and back toward a receipt. Both keep their identity.
    const shoulder = source ? 0.18 : -0.18;
    const arc = (side) => {
      const point = (dx, dy) => quantize(pos + dx * half) + ' ' + quantize(center + side * dy);
      return `M${point(-1, baseline)}
        C${point(-0.58, baseline)} ${point(shoulder - 0.42, high)} ${point(shoulder, high)}
        C${point(shoulder + 0.39, high)} ${point(0.64, baseline)} ${point(1, baseline)}`;
    };
    const a = arc(direction),
      b = arc(-direction);
    const selected = i === cursor;
    const label = messageColor(e);
    // Single identities retain both tapes. Only a real partner change swaps them.
    pulses.push(h`<g class="stitch ${selected ? 'keyed' : ''} ${source ? 'sent' : 'received'} ${label}" data-index="${i}">
      <path d="${a}" class="warp"/><path d="${b}" class="weft"/>
      <path class="etch" d="${a}" pathLength="100"/>
      ${(selected || label || e.artifact) && h`<circle class="marker ${label}" cx="${pos}" cy="${center}" r="${selected ? 3.6 : 2.9}"/>`}
      <title>${eventDate(e)} · ${human(e.kind)} · ${short(e.text, 110)}</title>
    </g>`);
    start = quantize(pos + half);
  }
  silence(width, direction);
  return h`<path class="quiet-line warp" d="${rests[0].join(' ')}"/>
           <path class="quiet-line weft" d="${rests[1].join(' ')}"/>${pulses}`;
}

function progressStrip(events, idx, xAt, height, base, width) {
  const yAt = (i) => quantize(height - 12 - ((height - base - 24) * clamp(events[i].progress, 0, 100)) / 100);
  const path = events
    .map((e, i) => {
      if (!i) return `M${xAt(0)} ${yAt(0)}`;
      const mid = quantize((xAt(i) + xAt(i - 1)) / 2);
      return `C${mid} ${yAt(i - 1)} ${mid} ${yAt(i)} ${xAt(i)} ${yAt(i)}`;
    })
    .join(' ');
  const last = xAt(events.length - 1);
  const id = serial();
  return h`<g class="progress-strip">
    <defs><linearGradient id="${id}" x1="0" y1="0" x2="0" y2="1">
      <stop stop-color="#8de9d9" stop-opacity=".18"/><stop offset="1" stop-color="#8de9d9" stop-opacity="0"/>
    </linearGradient></defs>
    <path d="M0 ${base}H${width}" class="datum"/>
    <path d="${path}L${last} ${height}H${xAt(0)}Z" fill="${paint(id)}"/>
    <path class="progress-line" d="${path}"/>
    ${events.map(
      (e, i) =>
        i > 0 &&
        e.progress < events[i - 1].progress &&
        h`<g class="loss">
      <line x1="${xAt(i)}" y1="${base + 6}" x2="${xAt(i)}" y2="${yAt(i)}"/>
      <path d="M${xAt(i) - 4} ${base + 4}h8l-4 5Z"/>
      <circle cx="${xAt(i)}" cy="${yAt(i)}" r="3.3" class="marker bad"/>
      <title>${events[i - 1].progress}% → ${e.progress}% · ${eventDate(e)}</title>
    </g>`,
    )}
    <circle cx="${xAt(idx)}" cy="${yAt(idx)}" r="4.2" class="marker needle"/>
  </g>`;
}
export function threads(p, events, idx, compact = false, moving = false, joined = false) {
  if (!p?.roles?.length || !events.length)
    return empty('timeline', 'Waiting for recorded events', 'Lanes appear when the office records work.');
  const cursor = clamp(idx, 0, events.length - 1);
  const rows = [...p.roles];
  const names = indexRoles(rows);
  if (events.some((e) => !names.has(e.actor) && !names.has(e.target)))
    rows.push({ name: 'Office', partners: [] });
  const lanes = rows.map(() => []);
  events.forEach((e, i) => {
    const a = names.get(e.actor),
      b = names.get(e.target);
    if (a != null) lanes[a].push({ i, e, id: e.actor, source: true });
    if (b != null && b !== a) lanes[b].push({ i, e, id: e.target, source: false });
    if (a == null && b == null) lanes.at(-1).push({ i, e, id: e.actor, source: true });
  });
  const pitch = compact ? 32 : 42,
    cap = 20;
  const base = cap + pitch * rows.length,
    height = base + (compact ? 54 : 68);
  const width = Math.max(452, 40 + 25 * (events.length - 1));
  const step = (width - 40) / Math.max(1, events.length - 1);
  const xAt = (i) => quantize(20 + i * step);
  const paths = lanes.map((lane, row) => {
    const center = cap + (row + 0.5) * pitch;
    return h`<g class="thread-row ${tone(row)} ${!lane.length ? 'idle' : ''}">
      ${strand(rows[row], lane, center, xAt, pitch, step, width, cursor)}
    </g>`;
  });
  const needle = xAt(cursor),
    progress = events[cursor].progress;
  const wentBack = cursor > 0 && events[cursor - 1].progress > progress;
  const rulers = events.map((e, i) => `M${xAt(i)} 2v${i % 5 === 0 ? 11 : 6}`).join(' ');
  return h`<div class="threads ${compact ? 'compact' : ''} ${moving ? 'advancing' : ''}" style="--rh:${pitch}px;--rows:${rows.length};--units:${height}">
    <div class="labels">
      ${rows.map(
        (r, i) => h`<div class="lane-label ${tone(i)} ${lanes[i].some((x) => x.i === cursor) ? 'engaged' : ''}">
        <i></i><span class="lane-name" title="${r.name}">${r.name}</span></div>`,
      )}
      <div class="lane-label number ${wentBack ? 'reversal' : ''}"><small>Progress</small>
        <b>${wentBack ? '↓ ' : ''}${progress}%</b>
        ${joined && wentBack && h`<small class="prior-step">from ${events[cursor - 1].progress}%</small>`}</div>
    </div>
    <div class="thread-scroll" role="region" tabindex="0" aria-label="Woven timeline. ${joined ? 'Use the Left and Right keys to step through events. ' : ''}Choose an event in the ledger or use the scrubber below." data-selected="${needle}">
      <svg viewBox="0 0 ${width} ${height}" aria-hidden="true" class="weave" style="min-width:${width}px"
        width="100%" height="${height}" preserveAspectRatio="none" data-count="${events.length}" data-width="${width}" data-step="${step}">
        <path class="ruler" d="${rulers}"/>
        <rect class="aperture" x="${needle - 10}" y="1" width="20" height="${height - 2}" rx="8"/>
        <line x1="${needle}" y1="7" x2="${needle}" y2="${height - 7}" class="playhead"/>
        <path d="M${needle - 5} 1h10l-5 8zM${needle - 5} ${height - 1}h10l-5 -8z" class="tip"/>
        ${paths}${progressStrip(events, cursor, xAt, height, base, width)}
      </svg>
    </div>
  </div>`;
}
export function scrubber(events, idx, playing, live) {
  const max = events.length - 1;
  const marks = events.map((e, i) => {
    if (!interrupted(e) && !verified(e) && e.kind !== 'decision') return null;
    return h`<i class="${messageColor(e)}" style="left:${max ? (100 * i) / max : 50}%"></i>`;
  });
  return h`<div class="scrubber" role="group" aria-label="Replay controls">
    ${ib(playing ? 'stopReplay' : 'play', playing ? 'Pause replay' : 'Replay', playing ? 'pause' : 'play', '', 'playbutton')}
    <div class="seektrack">
      <div class="rail-scale" aria-hidden="true">${marks}</div>
      <input type="range" name="scrub" aria-label="Event position" min="0" max="${max}" value="${idx}"
        aria-valuetext="Event ${idx + 1} of ${max + 1}, ${eventDate(events[idx])}" step="1">
    </div>
    <span class="number">${idx + 1} / ${max + 1}</span>
    <div class="shuttle">${ib('previous', 'Previous event', 'left', '', '', idx <= 0 && h`disabled`)}
    ${ib('next', 'Next event', 'right', '', '', idx >= max && h`disabled`)}</div>
    ${btn('follow', 'Latest', '', '', live ? 'current-event' : 'soft')}
  </div>`;
}
export function traceEvent(s, e) {
  const parent = byID(s.events, e.cause),
    j = byID(s.jobs, e.job);
  const output = byID(j?.artifacts, e.artifact);
  return h`<div class="stack">
     <div class="between"><b>${human(e.kind)} · ${e.progress}%</b><small>${stamp(e.at)}</small></div>
     <div class="actions">${[e.actor, e.target].filter(Boolean).map((id) => {
       const a = byID(s.agents, id);
       return a ? btn('agent', a.name, 'team', id) : h`<b>${participant(s, id)}</b>`;
     })}</div>
     <p class="prose">${e.text}</p>
     ${output && artifact(output)}
     <dl class="facts">
       ${e.model && h`<dt>Model</dt><dd>${byID(s.profiles, e.model)?.name || e.model}</dd>`}
       ${e.tokens != null && h`<dt>Tokens</dt><dd>${e.tokens.toLocaleString()}</dd>`}
       ${e.latencyMs != null && h`<dt>Latency</dt><dd>${e.latencyMs} ms</dd>`}
       ${e.cost != null && h`<dt>Estimated cost</dt><dd>$${Number(e.cost).toFixed(5)}</dd>`}
       ${e.origin && h`<dt>Origin</dt><dd>${e.origin}</dd>`}
       <dt>Event</dt><dd class="mono">${e.id}</dd>
     </dl>
     ${parent && btn('eventDetail', 'Cause · ' + short(parent.text, 90), 'branch', parent.id)}
     ${s.events.filter((x) => x.cause === e.id).map((x) => btn('eventDetail', 'Effect · ' + short(x.text, 90), 'arrow', x.id))}
     ${j && h`<div class="actions"><a class="btn solid" href="${fragment('job', j.id, { view: 'time', event: e.id })}">Show in time ${icon('timeline', 16)}</a>${btn('branch', 'Branch here', 'branch', j.id, 'soft', h`data-cause="${e.id}"`)}</div>`}
  </div>`;
}
export function traceFeed(s, events, reverse = true, selected = '', selectable = false) {
  if (!events.length) return h`<p class="muted">No recorded events yet.</p>`;
  const list = reverse ? [...events].reverse() : events;
  return h`<ol class="ledger" aria-label="Recorded events">
    ${list.map(
      (
        e,
      ) => h`<li class="${messageColor(e)}"><button type="button" data-action="${selectable ? 'seek' : 'eventDetail'}" data-id="${e.id}" ${selected === e.id && h`aria-current="true"`}>
       <span class="ledger-top"><time title="${stamp(e.at)}">${eventDate(e)}</time><strong>${human(e.kind)}</strong><span class="number">${e.progress}%</span></span>
       <span class="who">${participants(s, e)}</span>
       <span class="what">${short(e.text, 165)}</span>
       ${e.artifact && h`<span class="who">${icon('file', 15)} Artifact attached</span>`}
    </button></li>`,
    )}
  </ol>`;
}
function keyFor(team) {
  return h`<div class="key">
    ${
      team
        ? h`<span><i class="key-route"></i>Route</span><span><i class="key-action"></i>Exchange</span>`
        : h`<span><i class="key-send" aria-hidden="true"></i>Sent</span><span><i class="key-receive" aria-hidden="true"></i>Received</span>`
    }
    <span><i class="key-red"></i>Correction</span>
    <span><i class="key-green"></i>Verified</span>
    <details><summary aria-label="How to read the ${team ? 'map' : 'timeline'}">${icon('info', 16)}</summary>
      <p>${
        team
          ? 'The two pieces of a paired lens identify its partners. A brighter route means the team has used it. The arrow shows the selected handoff. Choose a lens to inspect its work.'
          : 'Each column is a recorded event in order. A tall lens leans right for a send. A low lens leans left for a receipt. Quiet strands cross when the active partner changes. The bottom line tracks progress, including reversals.'
      }</p>
    </details>
  </div>`;
}
// The combined stage has one temporal cursor. Both views receive the same
// ledger slice, even when the user switches views while a job is still running.
function jointFocus(s, e, following) {
  if (!e) return h`<div class="event-focus"><span>Waiting for the first recorded event</span></div>`;
  return h`<div class="event-focus ${messageColor(e)}" data-id="${e.id}">
    <button class="event-narrative" type="button" data-action="eventDetail" data-id="${e.id}">
      <span class="event-line">
        <time datetime="${e.at}" title="${stamp(e.at)}">${eventDate(e)}</time>
        <strong>${human(e.kind)}</strong><span class="together-who">${participants(s, e)}</span>
        ${icon('upRight', 13)}
      </span>
      <span class="event-sentence" title="${e.text}">
        <span class="sr">${following ? 'Latest' : 'Selected'} event. </span>${short(e.text, 175) || human(e.kind)}
      </span>
    </button>
    ${e.artifact && btn('artifact', 'Evidence', 'file', e.artifact, 'evidence-link')}
  </div>`;
}
function combinedKey() {
  return h`<div class="key">
    <span><i class="key-route"></i>Route</span>
    <span><i class="key-action"></i>Exchange</span>
    <span><i class="key-send" aria-hidden="true"></i>Sent</span>
    <span><i class="key-receive" aria-hidden="true"></i>Received</span>
    <span><i class="key-red"></i>Correction</span>
    <span><i class="key-green"></i>Verified</span>
    <details>
      <summary aria-label="How to read both views">${icon('info', 16)}</summary>
      <p>Select a lens to inspect a role. The arrow shows a handoff. Each column records one event.
      A tall lens leans right for a send. A low lens leans left for a receipt. Quiet strands cross when partners change.
      Select an event or focus the timeline and use the arrow keys. Progress can drop when the work changes.</p>
    </details>
  </div>`;
}
function together(s, j, p, events, idx, playback, moving, seekOnly) {
  const following = playback.cursor == null;
  const roles = p?.roles || [];
  return h`<div class="trace-layout together-view">
    <section class="diagram" aria-label="Team map and activity timeline">
      <div class="joint-header">
        <div class="trace-title">
          <div><b>${p?.name || j.preset}</b><small>${count(roles.flatMap((r) => r.partners).length, 'agent')} · ${count(p?.edges?.length || 0, 'path')}</small></div>
          ${btn('preset', 'Details', 'team', j.preset, 'linkish')}
        </div>
        ${jointFocus(s, events[idx], following)}
      </div>
      <div class="visual" id="visual">
        ${graph(p, events, idx, moving, false)}
        <div class="joint-timeline">${threads(p, events, idx, false, moving, true)}</div>
      </div>
      ${events.length > 0 && scrubber(events, idx, playback.playing, following)}
      ${combinedKey()}
    </section>
    ${
      !seekOnly &&
      h`<section class="journal" aria-labelledby="joint-ledger">
      <div class="between"><h2 id="joint-ledger">Ledger</h2><small>${count(events.length, 'event')}</small></div>
      <div class="ledger-scroll" id="ledger" role="region" aria-label="Recorded events">
        ${traceFeed(s, events, true, events[idx]?.id, true)}
      </div>
    </section>`
    }
  </div>`;
}
export function tracePanel(s, j, view, playback, seekOnly = false) {
  const p = s.frozen?.get(j.id) || byID(s.presets, j.preset);
  const events = s.events.filter((e) => e.job === j.id);
  const idx = traceKey(events, playback.cursor),
    e = events[idx];
  const following = playback.cursor == null;
  const moving = playback.playing || (j.status === 'running' && following);
  if (view === 'together') return together(s, j, p, events, idx, playback, moving, seekOnly);
  const compare = byID(s.jobs, playback.compare);
  const other = compare ? s.events.filter((e) => e.job === compare.id) : [];
  const otherIdx =
    events.length > 1 ? Math.round(((other.length - 1) * idx) / (events.length - 1)) : other.length - 1;
  const onTeam = view === 'team';
  const head = h`<div class="trace-title">
    <div><b>${p?.name || j.preset}</b>
    <small>${count(p?.roles?.flatMap((r) => r.partners).length || 0, 'agent')} · ${count(p?.edges?.length || 0, 'path')}</small></div>
    ${
      onTeam
        ? btn('preset', 'Details', 'team', j.preset, 'linkish')
        : h`<label class="compare"><span>Compare</span>
       <select name="compare" aria-label="Compare with another run">${options([['', 'None'], ...s.jobs.filter((x) => x.id !== j.id).map((x) => [x.id, short(x.title || x.brief, 46)])], playback.compare)}</select></label>`
    }
  </div>`;
  const visual = h`<div class="visual" id="visual">
    ${onTeam ? graph(p, events, idx, moving) : threads(p, events, idx, Boolean(compare), moving)}
    ${
      !onTeam &&
      compare &&
      h`<div class="trace-title compare-title"><div><b>${short(compare.title || compare.brief, 72)}</b><small>${count(other.length, 'event')} · Aligned by event fraction</small></div>
      <a class="link" href="${fragment('job', compare.id, { view: 'time' })}">Open ${icon('upRight', 14)}</a></div>
      ${threads(s.frozen?.get(compare.id) || byID(s.presets, compare.preset), other, otherIdx, true)}`
    }
  </div>`;
  return h`<div class="trace-layout ${onTeam ? 'team-view' : 'time-view'}">
    <section class="diagram" aria-label="${onTeam ? 'Team map' : 'Activity timeline'}">
      ${head}${visual}
      ${events.length > 0 && scrubber(events, idx, playback.playing, following)}
      ${keyFor(onTeam)}
    </section>
    <aside class="journal">
      <div class="between"><h2>Ledger</h2><small>${count(events.length, 'event')}</small></div>
      ${
        e &&
        h`<button class="event-focus ${messageColor(e)}" data-action="eventDetail" data-id="${e.id}">
        <span class="eyebrow">${following ? 'Latest event' : 'Selected event'} ${icon('upRight', 15)}</span>
        <b>${human(e.kind)} · ${e.progress}%</b>
        <span class="who">${participants(s, e)}</span>
        <span>${short(e.text, 195)}</span>
        ${e.artifact && h`<span class="event-file">${icon('file', 15)} View artifact</span>`}
      </button>`
      }
      <div class="ledger-scroll" id="ledger" role="region" tabindex="0" aria-label="Event ledger">
        ${!seekOnly && traceFeed(s, events, true, e?.id, true)}
      </div>
    </aside>
  </div>`;
}
export function mapInteractions(root, view, seek) {
  // The controller preserves the range during a drag. Sync the illuminated
  // segment on seek as well as on every keyboard or replay update.
  const scrub = root.querySelector('[name="scrub"]');
  if (scrub) {
    const percentage = Number(scrub.max) ? (100 * Number(scrub.value)) / Number(scrub.max) : 50;
    scrub.closest('.seektrack').style.setProperty('--travel', percentage + '%');
  }
  const observers = [];
  const holder = root.querySelector('.graph');
  if (holder) {
    const paper = holder.querySelector('.map-paper');
    const apply = () => {
      const r = holder.getBoundingClientRect();
      // Only the route field adapts to the available width. Glass geometry
      // and labels stay undistorted, and zoom scales the field as one object.
      const flat = holder.classList.contains('flat');
      const dense = holder.classList.contains('dense');
      const width = flat
        ? Math.max(Math.min(520, r.width), +holder.dataset.width * 0.8)
        : dense
          ? Math.max(660, r.width)
          : Math.min(1100, r.width);
      const height = dense && !flat ? Math.max(680, r.height) : r.height;
      const scale = view.zoom;
      paper.style.width = width + 'px';
      paper.style.height = height + 'px';
      const maxX = Math.max(0, (width * scale - r.width) / 2 + 60);
      const maxY = Math.max(0, (height * scale - r.height) / 2 + 60);
      view.x = clamp(view.x, -maxX, maxX);
      view.y = clamp(view.y, -maxY, maxY);
      paper.style.transform = `translate(-50%, -50%) translate(${view.x}px,${view.y}px) scale(${scale})`;
    };
    const zoom = (delta) => {
      const boundary = holder.getBoundingClientRect();
      view.zoom = clamp(
        view.zoom * delta,
        0.65,
        Math.max(3.5, (+holder.dataset.width / Math.max(1, boundary.width)) * 1.7),
      );
      apply();
    };
    let drag = null;
    holder.onpointerdown = (e) => {
      if (e.target.closest('button') || e.button !== 0) return;
      drag = [e.clientX - view.x, e.clientY - view.y];
      holder.setPointerCapture(e.pointerId);
    };
    const layer = paper.querySelector('.map-layer');
    const tilt = (e) => {
      if (e.pointerType !== 'mouse' || matchMedia('(prefers-reduced-motion: reduce)').matches) return;
      const rect = holder.getBoundingClientRect();
      const y = (e.clientX - rect.left) / rect.width - 0.5;
      const x = 0.5 - (e.clientY - rect.top) / rect.height;
      layer.style.transform = `perspective(1200px) rotateX(${x * 4}deg) rotateY(${y * 4}deg)`;
    };
    holder.onpointerleave = () => {
      layer.style.transform = 'none';
    };
    holder.onpointermove = (e) => {
      if (!drag) {
        tilt(e);
        return;
      }
      view.x = e.clientX - drag[0];
      view.y = e.clientY - drag[1];
      apply();
    };
    holder.onlostpointercapture = () => {
      drag = null;
    };
    holder.onwheel = (e) => {
      if (e.ctrlKey || e.metaKey) {
        e.preventDefault();
        zoom(e.deltaY > 0 ? 0.88 : 1.12);
      }
    };
    holder.onkeydown = (e) => {
      if (e.target !== holder) return;
      const move = { ArrowLeft: [32, 0], ArrowRight: [-32, 0], ArrowDown: [0, -32], ArrowUp: [0, 32] }[e.key];
      if (move) {
        view.x += move[0];
        view.y += move[1];
        e.preventDefault();
        apply();
      }
      if (['+', '=', '-'].includes(e.key)) {
        e.preventDefault();
        zoom(e.key === '-' ? 0.8 : 1.25);
      }
    };
    holder.querySelector('[data-action=fit]').onclick = () => {
      Object.assign(view, { x: 0, y: 0, zoom: 1 });
      apply();
    };
    holder.querySelector('[data-action=zoomIn]').onclick = () => zoom(1.25);
    holder.querySelector('[data-action=zoomOut]').onclick = () => zoom(0.8);
    holder.querySelectorAll('.node').forEach(
      (el) =>
        (el.onfocus = () => {
          if (!el.matches(':focus-visible')) return;
          if (el.getBoundingClientRect().width < 44) zoom(50 / Math.max(1, el.getBoundingClientRect().width));
          const a = holder.getBoundingClientRect(),
            b = el.getBoundingClientRect();
          if (a.left > b.left || a.right < b.right || a.top > b.top || a.bottom < b.bottom) {
            view.x += a.left + a.width / 2 - b.left - b.width / 2;
            view.y += a.top + a.height / 2 - b.top - b.height / 2;
            apply();
          }
        }),
    );
    const watcher = new ResizeObserver(apply);
    watcher.observe(holder);
    apply();
    observers.push(watcher);
  }
  root.querySelectorAll('.weave').forEach((el, i) => {
    const box = el.parentNode;
    const reveal = () => {
      const x = (+box.dataset.selected / +el.dataset.width) * el.getBoundingClientRect().width;
      box.scrollLeft = Math.max(0, x - box.clientWidth * 0.65);
    };
    const observer = new ResizeObserver(reveal);
    observer.observe(box);
    observers.push(observer);
    reveal();
    if (i !== 0) return;
    const jump = (requested, focus = false) => {
      const next = clamp(requested, 0, Number(el.dataset.count) - 1);
      if (!Number.isFinite(next)) return;
      seek(next);
      // seek() replaces the visual layer. Keep keyboard focus in the timeline.
      if (focus) root.querySelector('.thread-scroll')?.focus({ preventScroll: true });
    };
    el.onclick = (e) => {
      const r = el.getBoundingClientRect();
      if (!r.width) return;
      const x = ((e.clientX - r.left) * Number(el.dataset.width)) / r.width;
      jump(Math.round((x - 20) / Number(el.dataset.step)));
    };
    if (!box.closest('.together-view')) return;
    box.onkeydown = (e) => {
      if (e.altKey || e.metaKey || e.ctrlKey || e.shiftKey) return;
      const now = Number(scrub?.value);
      const positions = {
        ArrowLeft: now - 1,
        ArrowRight: now + 1,
        Home: 0,
        End: Number(el.dataset.count) - 1,
        PageUp: now - 5,
        PageDown: now + 5,
      };
      if (!Object.hasOwn(positions, e.key)) return;
      e.preventDefault();
      jump(positions[e.key], true);
    };
  });
  return () => observers.forEach((observer) => observer.disconnect());
}

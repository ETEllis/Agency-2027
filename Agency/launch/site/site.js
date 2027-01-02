'use strict';
const $ = (id) => document.getElementById(id);
const { credits, replay } = production;
const { events } = replay;
const names = new Map(credits.map((c) => [c.id, c.name]));
const creditNotes = [
  'The list became the opening credits. The founder had been doing every job in them.',
  'Four lines, one punchline. Count the words in the original draft using the file below.',
  'Keep the roles still. Let the column of “Me”s leave the frame.',
  'The producer insisted on a real destination for the final credit. Try the app link or download the preset.',
  'The editor chose a quiet reveal over a montage. The assignment sits still long enough to read.',
  'The checker flagged an unsupported claim. We then opened the actual preset and confirmed a fresh, empty brief.',
];
const labels = Object.fromEntries([
  ['director.lead', 'Office Director'],
  ['owner', 'Operator'],
  ['participant', 'Participant'],
  ['system', 'Office'],
  ...names,
]);
const pretty = {
  start: 'Assignment',
  route: 'Handoff',
  evidence: 'Evidence',
  working: 'Work started',
  artifact: 'File saved',
  message: 'Editorial note',
  decision: 'Review requested',
  approval: 'Decision recorded',
  complete: 'Complete',
};
const who = (e) => (labels[e.actor] || 'Office') + (e.target ? ' → ' + (labels[e.target] || 'Operator') : '');
const media = $('hero');
const theater = $('theater');
function playFrom(time) {
  stop();
  const shape = matchMedia('(orientation: portrait)').matches ? 'vertical' : 'wide';
  const clip = 'assets/Agency-hero-' + shape;
  if (!media.currentSrc.endsWith(clip + '.mp4')) {
    media.poster = 'assets/poster' + (shape === 'vertical' ? '-vertical' : '') + '.jpg';
    media.querySelector('track').src = clip + '.vtt';
    media.src = clip + '.mp4';
  }
  if (!theater.open) theater.showModal();
  media.controls = true;
  media.currentTime = time;
  const action = $('play-sound');
  action.hidden = true;
  media.play().catch((error) => {
    if (!theater.open || !media.paused || error.name === 'AbortError') return;
    if (error.name !== 'NotAllowedError') return media.focus();
    action.hidden = false;
    action.focus({ preventScroll: true });
  });
}
// Browser policy may decline playback on a direct film link. Keep the
// opening frame until the visitor can start the full mix in one tap.
$('play-sound').onclick = () => {
  media.muted = false;
  media.play().catch(() => media.focus());
};
media.addEventListener('playing', () => { $('play-sound').hidden = true; });
$('play').onclick = () => playFrom(0);
$('founder-edit').onclick = () => playFrom(25);
$('close').onclick = () => theater.close();
$('after').onclick = () => theater.close();
theater.addEventListener('close', () => {
  media.pause();
  if (location.hash === '#watch') history.replaceState(null, '', location.pathname + location.search);
});
theater.addEventListener('click', (e) => {
  if (e.target === theater) theater.close();
});
media.addEventListener('ended', () => $('after').focus());
const svgNS = 'http://www.w3.org/2000/svg';
function svg(tag, props, text = '') {
  const el = document.createElementNS(svgNS, tag);
  for (const [k, v] of Object.entries(props)) el.setAttribute(k, v);
  if (text) el.textContent = text;
  $('chart').append(el);
  return el;
}
const ids = [...names.keys(), 'office'];
const palette = ids.map((_, i) => 'var(--lane-' + i + ')');
const row = (actor) => Math.max(0, ids.indexOf(names.has(actor) ? actor : 'office'));
const y = (i) => 36 + i * 53;
const x = (i) => 204 + (784 * i) / (events.length - 1);
ids.forEach((id, i) => {
  svg(
    'text',
    { x: 4, y: y(i) + 7, fill: 'currentColor', 'font-size': 22, 'font-family': 'Instrument Sans, sans-serif' },
    names.get(id) || 'Office',
  );
  svg('line', { x1: 191, x2: 1004, y1: y(i), y2: y(i), stroke: palette[i], opacity: 0.23, 'stroke-width': 2 });
});
events.forEach((e, i) => {
  const a = row(e.actor);
  if (e.target && a !== row(e.target)) {
    const b = row(e.target);
    svg('path', {
      d:
        'M' +
        x(i) +
        ' ' +
        y(a) +
        ' C ' +
        (x(i) + 18) +
        ' ' +
        y(a) +
        ' ' +
        (x(i) - 18) +
        ' ' +
        y(b) +
        ' ' +
        x(i) +
        ' ' +
        y(b),
      stroke: palette[a],
      fill: 'none',
      'stroke-width': 2.8,
      opacity: 0.65,
    });
    svg('circle', { cx: x(i), cy: y(b), r: 5, fill: palette[b] });
  }
  svg('circle', {
    cx: x(i),
    cy: y(a),
    r: e.proof ? 10 : 6,
    stroke: palette[a],
    fill: e.proof ? palette[a] : 'var(--chart)',
    'stroke-width': 3,
  });
  const li = document.createElement('li');
  const b = document.createElement('button');
  b.type = 'button';
  b.textContent = (pretty[e.kind] || e.kind) + ' · ' + who(e);
  b.onclick = () => {
    stop();
    select(i);
    $('seek').focus();
  };
  li.append(b);
  $('list').append(li);
});
const ruler = svg('line', {
  y1: 8,
  y2: 384,
  stroke: 'currentColor',
  'stroke-dasharray': '5 6',
  'stroke-width': 2,
});
const halo = svg('circle', { r: 16, stroke: 'currentColor', 'stroke-width': 3, fill: 'none' });
$('seek').max = events.length;
let timer,
  idx = 0,
  activeCredit = 1;
const stop = () => {
  clearInterval(timer);
  timer = null;
  $('toggle').textContent = 'Play replay';
};
function select(i) {
  const e = events[i];
  idx = i;
  ruler.setAttribute('x1', x(i));
  ruler.setAttribute('x2', x(i));
  halo.setAttribute('cx', x(i));
  halo.setAttribute('cy', y(row(e.actor)));
  $('clock').textContent =
    new Date(Date.parse(replay.started) + e.ms).toISOString().slice(11, 19) + ' UTC · ' + e.progress + '%';
  $('event').textContent = pretty[e.kind] || e.kind;
  $('who').textContent = who(e);
  $('receipt').textContent = e.proof
    ? 'SHA-256 · ' + e.proof.slice(0, 18) + '…'
    : e.kind === 'decision'
      ? 'Distribution requires separate approval.'
      : e.kind === 'message'
        ? 'The operator checked the copy against its source.'
        : 'Recorded in the office ledger.';
  $('num').textContent = i + 1 + ' / ' + events.length;
  $('seek').value = i + 1;
  $('seek').setAttribute(
    'aria-valuetext',
    'Event ' + (i + 1) + ' of ' + events.length + '. ' + $('event').textContent + '. ' + who(e),
  );
}
function credit(n) {
  activeCredit = n;
  const entry = credits[n];
  $('by').textContent = entry.name + '   /   ' + entry.title;
  $('quote').textContent = '“' + entry.quote + '”';
  $('note').textContent = creditNotes[n];
  $('source').textContent = 'File · ' + entry.proof.slice(0, 10);
  $('source').title = 'SHA-256 ' + entry.proof;
  for (const [i, button] of [...$('roles').children].entries()) button.setAttribute('aria-pressed', i === n);
  stop();
  select(entry.index - 1);
}
credits.forEach((entry, n) => {
  const b = document.createElement('button');
  b.type = 'button';
  const count = document.createElement('img');
  count.width = 45;
  count.height = 45;
  count.alt = '';
  count.src = 'assets/crew-' + (n + 1) + '.svg';
  const arrow = document.createElement('span');
  arrow.className = 'arrow';
  arrow.textContent = '↗';
  arrow.setAttribute('aria-hidden', 'true');
  b.append(count, entry.name, arrow);
  b.onclick = () => credit(n);
  $('roles').append(b);
});
$('seek').oninput = (ev) => {
  stop();
  select(Number(ev.target.value) - 1);
};
$('jump').onclick = () => credit(activeCredit);
$('toggle').onclick = () => {
  if (timer) {
    stop();
    return;
  }
  if (idx === events.length - 1 || $('toggle').dataset.started !== 'yes') select(0);
  $('toggle').dataset.started = 'yes';
  $('toggle').textContent = 'Pause';
  timer = setInterval(() => {
    select(idx + 1);
    if (idx === events.length - 1) stop();
  }, 640);
};
document.addEventListener('visibilitychange', () => {
  if (document.hidden) stop();
});
if (
  ['localhost', '127.0.0.1', '[::1]'].includes(location.hostname) &&
  location.pathname.startsWith('/launch/')
) {
  document.querySelectorAll('.open-desk').forEach((el) => (el.href = '/'));
  document.querySelectorAll('.use').forEach((el) => (el.href = '/?team=launch'));
}
credit(1);

const RELEASE = 'https://github.com/ETEllis/Agency-2027/releases/download/v2.0.0-rc.3';
const TEAM_KEY = 'agency.pending-team';
const localPreview =
  ['localhost', '127.0.0.1', '[::1]'].includes(location.hostname) && location.pathname.startsWith('/launch/');

function androidDevice() {
  return /Android/i.test(navigator.userAgent);
}
function validTeam(id) {
  return typeof id === 'string' && /^[A-Za-z0-9._-]{1,64}$/.test(id);
}
function rememberTeam(id) {
  if (!validTeam(id)) return;
  try {
    localStorage.setItem(TEAM_KEY, id);
  } catch {
    /* Private windows can still open the installer. */
  }
}
function pendingTeam() {
  const fromQuery = new URLSearchParams(location.search).get('team');
  if (validTeam(fromQuery)) {
    rememberTeam(fromQuery);
    return fromQuery;
  }
  try {
    const stored = localStorage.getItem(TEAM_KEY) || '';
    return validTeam(stored) ? stored : '';
  } catch {
    return '';
  }
}
function androidTeamLink(team) {
  const fallback = new URL(location.href);
  fallback.searchParams.set('team', team);
  fallback.hash = 'get';
  return (
    'intent://team/' +
    encodeURIComponent(team) +
    '#Intent;scheme=agency;package=xyz.etellis.agency.studio;S.browser_fallback_url=' +
    encodeURIComponent(fallback.href) +
    ';end'
  );
}
function wireAndroidTeam() {
  if (!androidDevice()) return;
  const team = pendingTeam() || 'launch';
  document.querySelectorAll('[data-team]').forEach((el) => {
    const chosen = validTeam(el.dataset.team) ? el.dataset.team : team;
    el.href = androidTeamLink(chosen);
    el.addEventListener('click', () => rememberTeam(chosen));
  });
}
wireAndroidTeam();

// An ordinary checkout serves the campaign without distributing a binary.
// Only offer the packaged download if the archive and its digest are present.
async function showDownload() {
  const options = { cache: 'no-store', redirect: 'error', credentials: 'omit' };
  if (localPreview) {
    const manifest = await fetch('downloads/SHA256SUMS', options);
    if (!manifest.ok || !/^[a-f0-9]{64} [ *]Agency-Mac\.zip$/m.test(await manifest.text())) return;
    const archive = await fetch('downloads/Agency-Mac.zip', { ...options, method: 'HEAD' });
    if (!archive.ok || archive.headers.get('content-type')?.includes('text/html')) return;
    document.querySelectorAll('[data-source]').forEach((el) => (el.hidden = true));
    document.querySelectorAll('[data-package]').forEach((el) => (el.hidden = false));
    // The Android installer remains available even on an office with a Mac build.
    return;
  }
  const published = RELEASE + '/Agency-Mac.zip';
  document.querySelectorAll('a[data-package]').forEach((el) => {
    el.href = published;
  });
  document.querySelectorAll('[data-package]').forEach((el) => (el.hidden = false));
}
showDownload().catch(() => {
  /* Keep the source guide available offline. */
});

// The public page never contacts a visitor’s local office. The local team
// link is a deliberate user action and carries no credentials.
const menuKey = $('menu-key');
const siteLinks = $('site-links');
const compactMenu = matchMedia('(max-width: 880px)');
function menu(open) {
  menuKey.setAttribute('aria-expanded', String(open));
  menuKey.setAttribute('aria-label', open ? 'Close navigation' : 'Open navigation');
  siteLinks.toggleAttribute('data-open', open);
}
menuKey.addEventListener('click', () => {
  const open = menuKey.getAttribute('aria-expanded') !== 'true';
  menu(open);
  if (open) siteLinks.querySelector('a').focus({ preventScroll: true });
});
compactMenu.addEventListener('change', () => menu(false));
document.addEventListener('click', (event) => {
  if (!menuKey.contains(event.target)) menu(false);
});
document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape' && siteLinks.hasAttribute('data-open')) {
    menu(false);
    menuKey.focus();
  }
});
document.addEventListener('focusin', (event) => {
  if (!siteLinks.contains(event.target) && !menuKey.contains(event.target)) menu(false);
});

const officeScreens = {
  office: ['jpg', 'The Agency office with a blank brief, a handset and a team picker.',
    'Start with one Director, choose from twelve presets, or bring your own team.'],
  checkout: ['png', 'Tester flags the two discounts at the same point on the team map and the timeline.',
    'A one-dollar mistake sends the checkout test back to 27%. Both views show the same handoff.'],
};
let currentView = 'office';
function presentOffice() {
  const theme = document.documentElement.dataset.theme === 'dark' ? 'dark' : 'light';
  const [ext, alt, caption] = officeScreens[currentView];
  $('office-shot').src = 'assets/' + currentView + '-' + theme + '.' + ext;
  $('office-shot').alt = alt;
  $('office-full').href = $('office-shot').src;
  $('office-caption').textContent = caption;
}
const views = document.querySelectorAll('[data-view]');
views.forEach((node) => node.addEventListener('click', () => {
  currentView = node.dataset.view;
  views.forEach((item) => item.setAttribute('aria-pressed', String(item === node)));
  presentOffice();
}));
new MutationObserver(presentOffice).observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] });
presentOffice();

let resetCopy;
$('copy-start').addEventListener('click', async () => {
  const code = $('run-code');
  const control = $('copy-start');
  try {
    await navigator.clipboard.writeText(code.textContent);
    control.textContent = 'Copied';
  } catch {
    const selection = window.getSelection();
    const range = document.createRange();
    range.selectNodeContents(code);
    selection.removeAllRanges();
    selection.addRange(range);
    control.textContent = 'Select and copy';
  }
  clearTimeout(resetCopy);
  resetCopy = setTimeout(() => { control.textContent = 'Copy commands'; }, 2500);
});

function watchLink() {
  if (location.hash === '#watch') {
    playFrom(0); // Deep links use the same sound controls.
  }
}
window.addEventListener('hashchange', watchLink);
watchLink();

// Only an explicit action carries a draft to the next page in this tab. Keep it out of URLs.
function setupFieldNotes() {
  const notes = $('notes');
  const assignment = $('assignment');
  const copyBrief = $('copy-brief');
  const openBrief = $('open-brief');
  const manualBrief = $('manual-brief');
  const directions = {
    episode: 'Outline a YouTube travel episode in five scenes. Open with the strongest moment. Give each scene a shot, a line of narration and an edit cue. List missing footage separately.',
    guide: 'Write a compact travel guide. Start with a specific moment, then tell a visitor what to do, how to get there and what to check before leaving.',
    sponsor: 'Draft a short update to a sponsor. Separate what we filmed from what is still planned. End with one clear request. Never invent a product claim or promise a delivery date.',
  };
  let copiedTimer;
  const prepared = () => directions[assignment.value] + '\nUse only my notes. Flag missing facts, permissions and names to verify. Keep this as a draft.\n\n' + notes.value.trim();
  openBrief.addEventListener('click', () => {
    const team = {episode:'launch',guide:'research',sponsor:'director'}[assignment.value];
    if (!team || !notes.value.trim()) return;
    const local = location.pathname.startsWith('/launch/') && ['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname);
    const target = new URL(local ? '/' : 'desk/', location.href);
    target.searchParams.set('team', team);
    target.searchParams.set('field-notes', '1');
    try {
      sessionStorage.setItem('agency.field-notes.' + target.pathname, JSON.stringify({ brief: prepared(), time: Date.now() }));
      location.assign(target);
    } catch {
      manualBrief.value = prepared();
      manualBrief.hidden = false;
      manualBrief.select();
      openBrief.textContent = 'Select and copy your brief';
    }
  });
  function resetBrief() {
    clearTimeout(copiedTimer);
    manualBrief.hidden = true;
    manualBrief.value = '';
    copyBrief.disabled = openBrief.disabled = !notes.value.trim();
    copyBrief.textContent = 'Copy brief';
  }
  notes.addEventListener('input', resetBrief);
  assignment.addEventListener('change', resetBrief);
  copyBrief.addEventListener('click', async () => {
    clearTimeout(copiedTimer);
    const brief = prepared();
    try {
      await navigator.clipboard.writeText(brief);
      manualBrief.hidden = true;
      copyBrief.textContent = 'Copied';
      copiedTimer = setTimeout(resetBrief, 2500);
    } catch {
      manualBrief.value = brief;
      manualBrief.hidden = false;
      manualBrief.focus();
      manualBrief.select();
      copyBrief.textContent = 'Select and copy';
    }
  });

  const viewFinder = document.querySelectorAll('[data-scene]');
  const windowView = $('crossing-view');
  const daylight = windowView.alt;
  viewFinder.forEach(button => button.addEventListener('click', () => {
    const city = button.dataset.scene;
    windowView.src = 'assets/' + city + '.jpg';
    windowView.alt = city === 'Anafi' ? daylight : 'Seoul at night, with bridge lights reflected in the Han River.';
    viewFinder.forEach(item => item.setAttribute('aria-pressed', String(item === button)));
  }));

  enableNotebookDrag(document.querySelector('.desk'), document.querySelector('.notebook'));
}

function enableNotebookDrag(desk, card) {
  let x = 0, y = 0, press, lastTap, draggedLabel;
  const control = target => target.closest('textarea, select, input, button, a, [contenteditable]');
  function move(left, top) {
    // Layout offsets exclude the transform. Keep the whole surface in the photo,
    // even when a keyboard, manual copy field or rotation changes the free space.
    const minX = -card.offsetLeft, minY = -card.offsetTop;
    x = Math.max(minX, Math.min(left, minX + desk.clientWidth - card.offsetWidth));
    y = Math.max(minY, Math.min(top, minY + desk.clientHeight - card.offsetHeight));
    card.style.transform = 'translate(' + x + 'px, ' + y + 'px)';
  }
  function release(e) {
    if (!press || (e && press.id !== e.pointerId)) return;
    const { target, id } = press;
    press = undefined;
    card.removeAttribute('data-moving');
    if (target.hasPointerCapture(id)) target.releasePointerCapture(id);
  }
  const fit = new ResizeObserver(() => {
    release();
    lastTap = undefined;
    move(x, y);
  });
  fit.observe(desk, { box: 'border-box' });
  fit.observe(card, { box: 'border-box' });

  card.addEventListener('pointerdown', e => {
    if (!e.isPrimary || e.button !== 0 || press) return;
    draggedLabel = undefined;
    if (control(e.target)) {
      lastTap = undefined;
      return;
    }
    // Capture on the original target so a simple label tap still focuses its field.
    e.target.setPointerCapture(e.pointerId);
    press = { id: e.pointerId, target: e.target, x: e.clientX, y: e.clientY, left: x, top: y };
  });
  card.addEventListener('pointermove', e => {
    if (press?.id !== e.pointerId) return;
    const dx = e.clientX - press.x, dy = e.clientY - press.y;
    if (!press.moved) {
      if (Math.hypot(dx, dy) < 5) return;
      press.moved = true;
      lastTap = undefined;
      card.setAttribute('data-moving', '');
    }
    move(press.left + dx, press.top + dy);
  });
  card.addEventListener('pointerup', e => {
    if (press?.id !== e.pointerId) return;
    if (press.moved) {
      draggedLabel = press.target.closest('label');
    } else if (lastTap && e.timeStamp - lastTap.time < 350 &&
               Math.hypot(e.clientX - lastTap.x, e.clientY - lastTap.y) < 22) {
      move(0, 0);
      lastTap = undefined;
    } else {
      lastTap = { time: e.timeStamp, x: e.clientX, y: e.clientY };
    }
    release(e);
  });
  card.addEventListener('click', e => {
    // A drag on the label must not focus the editor or open its keyboard.
    if (e.detail && draggedLabel?.contains(e.target) && !control(e.target)) e.preventDefault();
    draggedLabel = undefined;
  });
  card.addEventListener('lostpointercapture', release);
  card.addEventListener('pointercancel', release);
  card.addEventListener('keydown', e => {
    if (e.target !== card || e.altKey || e.metaKey || e.ctrlKey || press) return;
    const step = { ArrowRight: [32, 0], ArrowLeft: [-32, 0], ArrowUp: [0, -32], ArrowDown: [0, 32] }[e.key];
    if (step) move(x + step[0], y + step[1]);
    else if (['Home', 'Enter', ' '].includes(e.key)) move(0, 0);
    else return;
    e.preventDefault();
  });
}
setupFieldNotes();

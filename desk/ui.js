// Static templates are trusted. All interpolated data, including tool output, is text.
const escaped = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
class Markup {
  constructor(text) {
    this.text = text;
  }
}
function render(value) {
  if (value instanceof Markup) return value.text;
  if (value == null || value === false) return '';
  if (Array.isArray(value)) return value.map(render).join('');
  return String(value).replace(/[&<>"']/g, (c) => escaped[c]);
}
export function h(parts, ...values) {
  return new Markup(parts.reduce((s, part, i) => s + part + render(values[i]), ''));
}
export const $ = (selector, root = document) => root.querySelector(selector);
export const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
export function mount(elem, markup) {
  if (elem) elem.innerHTML = render(markup);
}
export function txt(selector, text, root) {
  const el = $(selector, root);
  if (el && el.textContent !== text) el.textContent = text;
}
export const byID = (items, id) => items?.find((item) => item.id === id);
export const clamp = (n, lo, hi) => Math.max(lo, Math.min(hi, n));
export const fragment = (name, id, more = {}) => '#' + new URLSearchParams({ [name]: id, ...more });
export const acr = (str) =>
  String(str || '')
    .trim()
    .split(/[\s._-]+/)
    .slice(0, 2)
    .map((w) => (w[0] || '').toUpperCase())
    .join('');
export const count = (n, unit, plural = unit + 's') => n + ' ' + (n === 1 ? unit : plural);
export const when = (iso) => {
  if (!iso || !Number.isFinite(Date.parse(iso))) return '—';
  const date = new Date(iso);
  const today = date.toDateString() === new Date().toDateString();
  return today
    ? date.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
    : date.toLocaleDateString([], {
        month: 'short',
        day: 'numeric',
        ...(date.getFullYear() !== new Date().getFullYear() && { year: 'numeric' }),
      });
};
export const stamp = (iso) =>
  iso ? new Date(iso).toLocaleString([], { dateStyle: 'medium', timeStyle: 'medium' }) : '—';
export const size = (bytes) =>
  bytes > 1024 * 1024
    ? (bytes / 1048576).toFixed(1) + ' MB'
    : bytes > 1023
      ? (bytes / 1024).toFixed(1) + ' KB'
      : (bytes || 0) + ' B';
export const human = (value) =>
  String(value || '')
    .replace(/[._-]+/g, ' ')
    .replace(/^\w/, (c) => c.toUpperCase());
export const displayAgent = (person, id) => person?.name || (id === 'user' ? 'You' : human(id));
export const stateLabel = (s) =>
  ({
    waiting: 'Needs you',
    queued: 'Queued',
    running: 'In progress',
    done: 'Complete',
    failed: 'Failed',
    cancelled: 'Cancelled',
    paused: 'Paused',
    pending: 'Review',
    approved: 'Approved',
    denied: 'Denied',
  })[s] || human(s);
export const isActive = (job) => ['running', 'queued', 'waiting', 'paused'].includes(job?.status);
export const sorted = (items, key = 'updated') =>
  [...items].sort((a, b) => Date.parse(b[key]) - Date.parse(a[key]));
export const short = (s, length = 120) =>
  String(s || '').length > length ? s.slice(0, length - 1) + '…' : s;
export const unique = (items) => [...new Set(items.filter(Boolean))];
export const field = (name, label, value = '', opts = {}) =>
  h`<label class="field"><span>${label}</span><input name="${name}" value="${value}" type="${opts.type || 'text'}" placeholder="${opts.placeholder || ''}" ${opts.required && h`required`} ${opts.readonly && h`readonly`} ${opts.min != null && h`min="${opts.min}"`} ${opts.max != null && h`max="${opts.max}"`} ${opts.step && h`step="${opts.step}"`} autocomplete="${opts.autocomplete || 'off'}">${opts.hint && h`<small>${opts.hint}</small>`}</label>`;
export const area = (name, label, value = '', placeholder = '', rows = 4, required = true) =>
  h`<label class="field"><span>${label}</span><textarea name="${name}" rows="${rows}" placeholder="${placeholder}" ${required && h`required`}>${value}</textarea></label>`;
export const options = (items, value) =>
  items.map((item) => {
    const [k, t, disabled] = Array.isArray(item) ? item : [item.id, item.name, item.disabled];
    return h`<option value="${k}" ${k === value && h`selected`} ${disabled && h`disabled`}>${t}</option>`;
  });
export const select = (name, label, items, value, hint = '') =>
  h`<label class="field"><span>${label}</span><select name="${name}">${options(items, value)}</select>${hint && h`<small>${hint}</small>`}</label>`;
export const checkbox = (name, label, checked = false, value = '1') =>
  h`<label class="check"><input type="checkbox" name="${name}" value="${value}" ${checked && h`checked`}><span>${label}</span></label>`;
export const profileOptions = (s) =>
  s.profiles.map((p) => [
    p.id,
    p.name + (p.local ? '' : ' · hosted') + (p.ready ? '' : ' · setup'),
    Boolean((s.localOnly || s.me?.owner === false) && !p.local),
  ]);
export const agentOptions = (s) =>
  s.agents.map((a) => [a.id, [a.role, a.name].filter(Boolean).join(' · ')]);
export const submit = (label, ic = 'arrow', cls = 'solid') =>
  h`<button class="btn ${cls}" type="submit">${label} ${ic && icon(ic, 17)}</button>`;
export const btn = (action, label, ic = '', id = '', cls = 'soft', extra = null) =>
  h`<button type="button" class="btn ${cls}" data-action="${action}" data-id="${id}" ${extra}>${ic && icon(ic, 17)}${label}</button>`;
export const ib = (action, label, ic, id = '', cls = '', extra = null) =>
  h`<button type="button" class="ib ${cls}" title="${label}" aria-label="${label}" data-action="${action}" data-id="${id}" ${extra}>${icon(ic)}</button>`;
export const empty = (ic, title, text, action) =>
  h`<div class="empty">${icon(ic, 28)}<h3>${title}</h3>${text && h`<p>${text}</p>`}${action}</div>`;
export const errorHTML = (message) =>
  h`<p class="alert" role="alert">${icon('warning', 18)}<span>${message}</span></p>`;
export const status = (s) => h`<span class="status ${s}"><i></i>${stateLabel(s)}</span>`;
export const artifact = (x) =>
  h`<button class="file" data-action="artifact" data-id="${x.id}">${icon('file')}<span>${x.name}</span><small>${size(x.size)}</small>${icon('upRight', 14)}</button>`;
export const access = (p) =>
  h`<span class="access">${icon('shield', 15)}${p?.access?.length ? p.access.join(' · ') : 'No additional access requested'}</span>`;
export const tagList = (list) =>
  h`<div class="tags">${list?.length ? list.map((v) => h`<span>${v}</span>`) : h`<span>None</span>`}</div>`;

const paths = {
  office: 'M3 21V5a2 2 0 0 1 2-2h9v18M14 8h5a2 2 0 0 1 2 2v11M2 21h20M7 7h3M7 11h3M7 15h3m7-3h1m-1 4h1',
  home: 'M3 11 12 3l9 8v8q0 2-2 2h-4v-7H9v7H5q-2 0-2-2Z',
  plus: 'M4 12h16M12 4v16',
  minus: 'M4 12h16',
  close: 'M6 6l12 12M18 6 6 18',
  check: 'M4 12l5 5L20 6',
  arrow: 'M4 12h16m-7-7 7 7-7 7',
  upRight: 'M5 19 19 5M6 5h13v13',
  send: 'M12 20V4m-7 7 7-7 7 7',
  down: 'm6 9 6 6 6-6',
  right: 'm9 5 7 7-7 7',
  left: 'm15 5-7 7 7 7',
  back: 'M20 12H4m7 7-7-7 7-7',
  menu: 'M3 6h18M3 12h18M3 18h18',
  rail: 'M5 4h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V6q0-2 2-2ZM9 4v16',
  search: 'M10.5 3a7.5 7.5 0 1 0 0 15 7.5 7.5 0 1 0 0-15ZM16 16l5 5',
  team: 'M10 4a3.6 3.6 0 1 0 0 7.2A3.6 3.6 0 1 0 10 4ZM3 20a7 6 0 0 1 14 0M16 4a3.7 3.7 0 0 1 0 7m2 3a6 6 0 0 1 3 5',
  room: 'M5 4h14a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9l-6 3V6q0-2 2-2ZM7 9h10M7 13h7',
  clock: 'M12 3a9 9 0 1 0 0 18 9 9 0 1 0 0-18ZM12 7v5l3.5 2',
  calendar: 'M5 5h14q2 0 2 2v12q0 2-2 2H5q-2 0-2-2V7q0-2 2-2ZM3 10h18M7 3v4M17 3v4M7 14h2m3 0h2M7 17h2',
  review: 'M3 13h5l1.5 3h5l1.5-3h5M3 13l3-8h12l3 8v5q0 2-2 2H5q-2 0-2-2ZM10 9l1.5 1.5L15 7',
  cog: 'M4 7h4m4 0h8M4 17h8m4 0h4M10 4.5a2.5 2.5 0 1 0 0 5 2.5 2.5 0 1 0 0-5ZM14 14.5a2.5 2.5 0 1 0 0 5 2.5 2.5 0 1 0 0-5Z',
  moon: 'M20 15A9 9 0 0 1 9 3 9 9 0 1 0 20 15Z',
  sun: 'M12 7a5 5 0 1 0 0 10 5 5 0 1 0 0-10ZM12 2v2m0 16v2M2 12h2m16 0h2M5 5l1 1m12 12 1 1M5 19l1-1M18 6l1-1',
  phone: 'M4.6 2.9h3.5l2.1 5.3-2.45 1.9a14.7 14.7 0 0 0 6.15 6.15l1.9-2.45 5.3 2.1v3.5c0 1.07-.84 1.85-1.93 1.76C10.34 20.45 3.55 13.66 2.84 4.83 2.75 3.74 3.53 2.9 4.6 2.9Z',
  model: 'M3 7l9-5 9 5v10l-9 5-9-5ZM3 7l9 5 9-5M12 12v10M8 4.5l9 5',
  wave: 'M3 10v4M7 6v12M12 3v18m5-15v12m4-8v4',
  shield: 'M12 2 4 5v6c0 5 3 8 8 11 5-3 8-6 8-11V5ZM9 12l2 2 4-4',
  refresh: 'M20 10a8 8 0 0 0-14-3L3 10m0-6v6h6m-5 4a8 8 0 0 0 14 3l3-3m0 6v-6h-6',
  stop: 'M5 5h14v14H5Z',
  pause: 'M8 5v14M16 5v14',
  play: 'M6 4v16l14-8Z',
  file: 'M5 3h9l5 5v13H5ZM13 3v6h6M9 13h6m-6 4h4',
  folder: 'M2 6a2 2 0 0 1 2-2h5l3 3h8a2 2 0 0 1 2 2l-1 10a2 2 0 0 1-2 1H5a2 2 0 0 1-2-1ZM3 10h18',
  branch:
    'M6 9a3 3 0 1 0 0-6 3 3 0 1 0 0 6ZM6 21a3 3 0 1 0 0-6 3 3 0 1 0 0 6ZM18 9a3 3 0 1 0 0-6 3 3 0 1 0 0 6ZM6 9v6m12-6q0 5-7 6l-2 2',
  swap: 'M4 8h16l-4-4m4 12H4l4 4',
  edit: 'M4 16 17 3l4 4L8 20l-5 1ZM14 6l4 4',
  download: 'M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5',
  upload: 'M12 15V3M7 8l5-5 5 5M4 15v5h16v-5',
  copy: 'M8 8h13v13H8ZM4 16H3V3h13v1',
  star: 'M12 2l3 6.5 7 1-5 5 1.2 7L12 18l-6.2 3.5 1.2-7-5-5 7-1Z',
  heart: 'M12 21C-6 10 6-1 12 7c6-8 18 3 0 14Z',
  info: 'M12 3a9 9 0 1 0 0 18 9 9 0 1 0 0-18ZM12 11v5m0-9v.5',
  warning: 'M12 3 2 21h20ZM12 9v5m0 3v.2',
  lock: 'M6 10h12a2 2 0 0 1 2 2v7q0 2-2 2H6q-2 0-2-2v-7a2 2 0 0 1 2-2ZM8 10V7a4 4 0 1 1 8 0v3m-4 5v2',
  screen: 'M3 4h18v13H3Zm9 13v3m-4 0h8',
  logout: 'M9 4H4v16h5m0-8h12l-4-4m4 4-4 4',
  expand: 'M4 10V4h6m4 0h6v6m0 4v6h-6m-4 0H4v-6',
  help: 'M12 3a9 9 0 1 0 0 18 9 9 0 1 0 0-18ZM9 9a3 3 0 0 1 6 0c0 2-3 2-3 4.5m0 3v.5',
  grid: 'M3 3h7v7H3Zm11 0h7v7h-7ZM3 14h7v7H3Zm11 0h7v7h-7Z',
  list: 'M3 6h1m4 0h13M3 12h1m4 0h13M3 18h1m4 0h13',
  timeline:
    'M2 6c5 0 5 5 10 5s5-5 10-5M2 11c5 0 5-5 10-5s5 5 10 5M2 16c5 0 5 4 10 4s5-4 10-4M2 20c5 0 5-4 10-4s5 4 10 4',
  graph:
    'M12 2a3 3 0 1 0 0 6 3 3 0 1 0 0-6ZM5 16a3 3 0 1 0 0 6 3 3 0 1 0 0-6ZM19 16a3 3 0 1 0 0 6 3 3 0 1 0 0-6ZM10 7 6 16m8-9 4 9m-10 3h8',
  sound: 'M3 9h4l5-4v14l-5-4H3ZM16 8a6 6 0 0 1 0 8m3-11a10 10 0 0 1 0 14',
  code: 'm7 7-5 5 5 5m10-10 5 5-5 5M14 4l-4 16',
  compass: 'M12 2a10 10 0 1 0 0 20 10 10 0 1 0 0-20ZM16 8l-2.4 5.6L8 16l2.4-5.6Z',
  flag: 'M5 21V3c5-3 9 4 15 0v10c-6 4-10-3-15 0',
};
export const icon = (name, size = 19) =>
  h`<svg aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[name] || paths.info}"/></svg>`;

// Glisse's glass projection is isolated from the document's interaction model.
// A native control remains a real button/link with or without SVG support.
import { createSpring, createBackdropLens, springing } from './glisse.js';

const muted = matchMedia('(prefers-reduced-motion: reduce)');
const opaque = matchMedia('(prefers-reduced-transparency: reduce), (forced-colors: active)');
const refracts =
  typeof CSS !== 'undefined' &&
  CSS.supports('backdrop-filter', 'url("#sample")') &&
  /Chrom(e|ium)\//.test(navigator.userAgent);
const options = {
  strength: 1.26,
  dispersion: 0.39,
  depth: 0.26,
  maxDepth: 16,
  dome: 0,
  splay: 1,
  relative: true,
  bezel: true,
  paintsLight: true,
};
const lenses = new Map();
const sizes = new ResizeObserver((entries) => {
  for (const { target } of entries) lenses.get(target)?.refit();
});
function attach(node) {
  const lens = createBackdropLens(node, options);
  lenses.set(node, lens);
  lens.update(0.65);
  sizes.observe(node);
}
function rescan() {
  for (const [node, lens] of lenses) {
    if (node.isConnected && !opaque.matches) continue;
    lens.destroy();
    sizes.unobserve(node);
    lenses.delete(node);
  }
  if (!opaque.matches && refracts) {
    for (const node of document.querySelectorAll('[data-lens]')) {
      if (!lenses.has(node)) attach(node);
    }
  }
}
let reactFrame = 0;
function schedule() {
  if (!reactFrame)
    reactFrame = requestAnimationFrame(() => {
      reactFrame = 0;
      rescan();
    });
}
const observed = new MutationObserver(schedule);
observed.observe(document.getElementById('app'), { childList: true, subtree: true });
opaque.addEventListener('change', schedule);
new MutationObserver(() => {
  for (const lens of lenses.values()) lens.refit();
}).observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] });
schedule();

const springs = new WeakMap();
const keySelector = '.station-key,.talk-key,#go,.optic a,.optic button,.decisions-key,.add-brief,.play-chip';
function shift(key, target) {
  if (!key || key.disabled || muted.matches || opaque.matches) return;
  let spring = springs.get(key);
  if (!spring) {
    spring = createSpring(0, 620, 43, (f) => {
      if (!key.isConnected) return;
      key.style.setProperty('--depth', f.toFixed(4));
    });
    springs.set(key, spring);
  }
  spring.set(target);
}
let held = null;
function release() {
  if (held) shift(held, 0);
  held = null;
}
document.addEventListener(
  'pointerdown',
  (e) => {
    if (!e.isPrimary || e.button !== 0) return;
    release();
    held = e.target.closest?.(keySelector);
    shift(held, 1);
  },
  true,
);
for (const t of ['pointerup', 'pointercancel', 'blur']) window.addEventListener(t, release, true);
document.addEventListener(
  'pointermove',
  (e) => {
    if (muted.matches || opaque.matches || e.pointerType !== 'mouse') return;
    // Do not remeasure the bevel while its press spring is still settling.
    if (e.buttons && springing()) return;
    const target = e.target.closest?.(keySelector);
    if (!target) return;
    const rect = target.getBoundingClientRect();
    if (rect.width && rect.height) {
      target.style.setProperty('--light-x', ((100 * (e.clientX - rect.left)) / rect.width).toFixed(1) + '%');
      target.style.setProperty('--light-y', ((100 * (e.clientY - rect.top)) / rect.height).toFixed(1) + '%');
    }
  },
  { passive: true },
);

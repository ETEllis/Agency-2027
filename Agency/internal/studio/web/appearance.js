// Run before first paint. Only an explicit choice overrides the operating system.
(() => {
  'use strict';
  const root = document.documentElement;
  const key = 'agency.appearance';
  const night = matchMedia('(prefers-color-scheme: dark)');
  const valid = (v) => (v === 'dark' || v === 'light' ? v : 'system');

  function syncControls() {
    const label = root.dataset.theme === 'dark' ? 'Switch to light appearance' : 'Switch to dark appearance';
    for (const b of document.querySelectorAll('[data-action="theme"]')) {
      b.setAttribute('aria-label', label);
      b.title = label;
    }
    for (const input of document.querySelectorAll('input[name="appearance"]')) {
      input.checked = input.value === root.dataset.appearance;
    }
    for (const select of document.querySelectorAll('select[name="appearance"]')) {
      select.value = root.dataset.appearance;
    }
  }
  function apply(value, save = false) {
    const choice = valid(value);
    root.dataset.appearance = choice;
    root.dataset.theme = choice === 'system' ? (night.matches ? 'dark' : 'light') : choice;
    if (save) {
      try {
        localStorage.setItem(key, choice);
      } catch {
        // Storage may be disabled. The in-memory choice still works.
      }
    }
    syncControls();
  }
  let initial;
  try {
    initial = localStorage.getItem(key);
  } catch {}
  apply(initial);
  document.addEventListener('DOMContentLoaded', syncControls);
  document.addEventListener('click', (event) => {
    if (event.target.closest?.('button[data-action="theme"]:enabled'))
      apply(root.dataset.theme === 'dark' ? 'light' : 'dark', true);
  });
  document.addEventListener('change', (event) => {
    if (event.target.matches?.('[name="appearance"]')) apply(event.target.value, true);
  });
  night.addEventListener('change', () => {
    if (root.dataset.appearance === 'system') apply('system');
  });
  window.addEventListener('storage', (event) => {
    if (event.key === key || event.key === null) apply(event.newValue);
  });
})();

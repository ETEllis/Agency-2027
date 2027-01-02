// Earcons never signal state on their own. Labels and the ledger always win.
// This module is inert until an explicit device gesture.
const cues = {
  select: 8,
  switch: 7,
  send: 13,
  lift: 10,
  dock: 7,
  step: 4,
  review: [9, 46, 8],
  complete: [7, 34, 14],
  attention: [14, 38, 10],
};
export function changeCue(before, after) {
  if (!before || before.rev >= after.rev) return '';
  const pending = new Set(before.decisions.map((d) => d.id));
  if (after.decisions.some((d) => d.status === 'pending' && !pending.has(d.id))) return 'review';
  const active = new Set(
    before.jobs.filter((j) => ['queued', 'running', 'waiting', 'paused'].includes(j.status)).map((j) => j.id),
  );
  const work = after.jobs.filter((j) => active.has(j.id));
  if (work.some((j) => j.status === 'failed')) return 'attention';
  return work.some((j) => j.status === 'done') ? 'complete' : '';
}
function saved(key, fallback) {
  try {
    const v = localStorage.getItem('agency.' + key);
    return v === null ? fallback : v === 'on';
  } catch {
    return fallback;
  }
}
export function makeFeedback() {
  const supported = typeof navigator.vibrate === 'function' && navigator.maxTouchPoints > 0;
  const options = { sound: saved('sound', true), haptics: supported && saved('haptics', true), supported };
  const decoded = new Map();
  const active = new Set();
  const last = new Map();
  let ctx,
    enabled = false,
    recording = false,
    generation = 0,
    announced = false;
  function stop() {
    generation++;
    for (const src of active) {
      try {
        src.stop();
      } catch {}
    }
    active.clear();
    if (supported && enabled && options.haptics) navigator.vibrate(0);
  }
  function load(name) {
    if (!decoded.has(name)) {
      decoded.set(
        name,
        fetch('./agency_' + name + '.wav', { cache: 'force-cache' })
          .then((r) => {
            if (!r.ok) throw new Error();
            return r.arrayBuffer();
          })
          .then((bytes) => ctx.decodeAudioData(bytes))
          .catch(() => {
            decoded.delete(name);
            return null;
          }),
      );
    }
    return decoded.get(name);
  }
  function unlock() {
    if (!options.sound || !window.AudioContext || recording || document.hidden) return;
    try {
      if (!ctx || ctx.state === 'closed') {
        ctx = new AudioContext({ latencyHint: 'interactive' });
        for (const name of Object.keys(cues)) load(name);
      }
      if (ctx.state === 'suspended') ctx.resume().catch(() => {});
    } catch {
      /* Text and touch feedback remain available. */
    }
  }
  function arm(event) {
    if (!event.isTrusted) return;
    enabled = true;
    unlock();
  }
  for (const type of ['pointerdown', 'keydown', 'click'])
    document.addEventListener(type, arm, { capture: true, passive: true });
  document.addEventListener('visibilitychange', () => {
    announced = false;
    if (document.hidden) stop();
  });
  window.addEventListener('pagehide', stop);
  function play(name, preview = false) {
    if (!enabled || recording || document.hidden || !Object.hasOwn(cues, name)) return;
    if (!preview && !document.hasFocus()) return;
    const time = performance.now();
    if (!preview && time - (last.get(name) ?? -1000) < (name === 'step' ? 80 : 140)) return;
    last.set(name, time);
    if (options.haptics && supported) {
      try {
        navigator.vibrate(cues[name]);
      } catch {}
    }
    if (!options.sound || !ctx) return;
    const mark = generation;
    load(name)
      .then((buffer) => {
        if (
          !buffer ||
          !ctx ||
          ctx.state !== 'running' ||
          document.hidden ||
          recording ||
          mark !== generation ||
          !options.sound ||
          performance.now() - time > (preview ? 1000 : 230)
        )
          return;
        const source = ctx.createBufferSource();
        source.buffer = buffer;
        const gain = ctx.createGain();
        gain.gain.value = preview ? 0.78 : 0.56;
        source.connect(gain).connect(ctx.destination);
        active.add(source);
        source.onended = () => {
          source.disconnect();
          gain.disconnect();
          active.delete(source);
        };
        source.start();
      })
      .catch(() => {});
  }
  function configure(key, on) {
    if (!['sound', 'haptics'].includes(key)) return;
    stop();
    options[key] = on && (key !== 'haptics' || supported);
    try {
      localStorage.setItem('agency.' + key, options[key] ? 'on' : 'off');
    } catch {}
    unlock();
    if (options[key]) play('select', true);
  }
  return {
    options,
    play,
    configure,
    voice(activeNow) {
      if (activeNow === recording) return;
      recording = activeNow;
      stop();
    },
    disconnected() {
      announced = false;
    },
    observe(before, after) {
      if (announced && document.hasFocus()) play(changeCue(before, after));
      announced = !document.hidden;
    },
  };
}

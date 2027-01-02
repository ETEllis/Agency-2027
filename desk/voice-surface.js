// Keep one real canvas, one audio session and one transcript throughout the
// transition. While it floats, the work surface is visible and interactive.
export function floatDirector(panel, dialog, signal, stop, interrupt, origin) {
  const strip = dialog.querySelector('.voice-cradle');
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  let flying = false,
    scroll = 0,
    transition,
    returning;
  let drag,
    suppressClick = false,
    landing = false;
  const launcher = () =>
    origin?.isConnected ? origin : origin && document.querySelector('.talk-key[data-action="call"]');
  function mark(active) {
    document.documentElement.toggleAttribute('data-director-live', active);
    const key = launcher();
    if (!key) return;
    key.setAttribute(
      'aria-label',
      active ? 'End voice and return to the Director' : 'Start voice call with the Director',
    );
    key.title = active ? 'End voice · Esc' : 'Call the Director · press Escape to end';
  }
  const duration = () => (motion.matches || document.hidden ? 0 : 400);
  function stopTransition() {
    transition?.cancel();
    returning?.cancel();
  }
  function flight(key, outward) {
    const travel = strip.getBoundingClientRect();
    if (!duration() || !strip.animate || !key?.width || !travel.height) return;
    const x = key.left + key.width / 2 - travel.left - travel.width / 2;
    const y = key.top + key.height / 2 - travel.top - travel.height / 2;
    const ratio = key.width / travel.height;
    const frame = (f, drop, scale) =>
      'translate3d(' + x * f + 'px,' + (y * f + drop) + 'px,0) scale(' + scale + ')';
    const poses = [
      { transform: frame(1, 0, ratio) },
      { transform: frame(0.32, 22, ratio + (1 - ratio) * 0.85) },
      { transform: frame(0, 0, 1) },
    ];
    transition = strip.animate(outward ? poses : poses.reverse(), {
      duration: outward ? 480 : 360,
      easing: outward ? 'cubic-bezier(.18,.76,.34,1)' : 'cubic-bezier(.32,0,.36,1)',
    });
    return transition;
  }
  function switchLayer(start) {
    panel.dataset.movingDirector = 'true';
    panel.close();
    panel.classList.toggle('floating-director', start);
    panel.classList.remove('direct-connect');
    if (start) panel.show();
    else {
      panel.showModal();
      panel.scrollTop = scroll;
    }
    delete panel.dataset.movingDirector;
  }
  let homeFrame;
  function fly() {
    if (flying || landing || !panel.open || signal.aborted) return;
    stopTransition();
    scroll = panel.scrollTop;
    homeFrame = (launcher() || strip).getBoundingClientRect();
    mark(true);
    flying = true;
    switchLayer(true);
    strip.title = 'End voice · Esc. Press I to interrupt a reply. Drag to move.';
    strip.setAttribute('aria-keyshortcuts', 'Escape I');
    flight(homeFrame, true);
    strip.focus({ preventScroll: true });
  }
  function dock() {
    if (!flying || !panel.open || signal.aborted) return;
    stopTransition();
    flying = false;
    landing = true;
    drag = null;
    const end = () => {
      if (signal.aborted || !landing || !dialog.isConnected || !panel.open) return;
      landing = false;
      strip.style.removeProperty('--offset-x');
      strip.style.removeProperty('--offset-y');
      strip.removeAttribute('title');
      strip.removeAttribute('aria-keyshortcuts');
      mark(false);
      switchLayer(false);
      if (duration() && panel.animate)
        returning = panel.animate(
          [
            { opacity: 0.28, transform: 'scale(.97)' },
            { opacity: 1, transform: 'scale(1)' },
          ],
          { duration: 190, easing: 'ease-out' },
        );
      strip.focus({ preventScroll: true });
      origin = null;
    };
    const animation = flight(launcher()?.getBoundingClientRect() || homeFrame, false);
    if (!animation) end();
    else {
      animation.finished.then(end, () => {});
      const timer = setTimeout(end, 480);
      signal.addEventListener('abort', () => clearTimeout(timer), { once: true });
    }
  }
  function position(x, y) {
    const frame = strip.getBoundingClientRect();
    const left = Math.max(0, Math.min(innerWidth - frame.width, x));
    const top = Math.max(0, Math.min(innerHeight - frame.height, y));
    strip.style.setProperty('--offset-x', left + 'px');
    strip.style.setProperty('--offset-y', top + 'px');
  }
  strip.addEventListener(
    'pointerdown',
    (e) => {
      if (!flying || !e.isPrimary || e.button !== 0) return;
      suppressClick = false;
      const frame = strip.getBoundingClientRect();
      drag = { id: e.pointerId, x: e.clientX, y: e.clientY, left: frame.left, top: frame.top };
      strip.setPointerCapture(e.pointerId);
    },
    { signal },
  );
  strip.addEventListener(
    'pointermove',
    (e) => {
      if (!flying || drag?.id !== e.pointerId) return;
      const x = e.clientX - drag.x,
        y = e.clientY - drag.y;
      if (!suppressClick && Math.hypot(x, y) < 6) return;
      suppressClick = true;
      transition?.cancel();
      position(drag.left + x, drag.top + y);
    },
    { signal },
  );
  strip.addEventListener(
    'lostpointercapture',
    () => {
      drag = null;
    },
    { signal },
  );
  strip.addEventListener(
    'click',
    (e) => {
      if (landing || (suppressClick && e.detail)) {
        e.stopPropagation();
        e.preventDefault();
      }
      suppressClick = false;
    },
    { signal },
  );
  window.addEventListener(
    'resize',
    () => {
      if (!flying) return;
      drag = null;
      strip.style.removeProperty('--offset-x');
      strip.style.removeProperty('--offset-y');
    },
    { signal },
  );
  document.addEventListener(
    'keydown',
    (e) => {
      if (!flying || e.defaultPrevented || e.isComposing) return;
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        stop();
      } else if (strip.contains(e.target) && !e.metaKey && !e.ctrlKey && !e.altKey) {
        if (e.key.toLowerCase() === 'i') {
          e.preventDefault();
          if (!e.repeat) interrupt();
        } else if (['ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight'].includes(e.key)) {
          e.preventDefault();
          const frame = strip.getBoundingClientRect();
          position(
            frame.left + 24 * ((e.key === 'ArrowRight') - (e.key === 'ArrowLeft')),
            frame.top + 24 * ((e.key === 'ArrowDown') - (e.key === 'ArrowUp')),
          );
        }
      }
    },
    { signal, capture: true },
  );
  return {
    fly,
    dock,
    dispose() {
      stopTransition();
      mark(false);
      if (flying || landing) {
        landing = false;
        panel.classList.remove('floating-director');
        panel.close();
      }
      flying = false;
    },
  };
}

// One continuous strip. The cross section is a thin, slightly cushioned
// capsule. At the seam both width AND thickness turn over. That gives the
// return a soft silhouette even when its face is almost edge-on.
const tau = Math.PI * 2;
const clamp = (v) => Math.max(0, Math.min(v, 1));
const blend = (a, b, f) => a + (b - a) * f;
// The spectrum stays inside the office palette. Only two measured voices
// can add the warm accent.
const graphite = [24, 34, 40],
  ocean = [36, 74, 92],
  haze = [170, 189, 199];
const ramp = [graphite, ocean, haze, [233, 236, 233], [108, 149, 160], [51, 85, 110], graphite];
const radius = 0.073;

function section(u, energy, phase) {
  const wave = Math.sin(2 * u - phase);
  const twist = 0.5 * u - 0.48 + 0.31 * energy * wave;
  const width =
    0.32 +
    energy * (0.055 + 0.035 * Math.cos(3 * u - phase)) +
    0.006 * Math.sin(5 * u + 0.6) +
    0.003 * Math.sin(9 * u - 1.1);
  return {
    width,
    c: Math.cos(twist),
    s: Math.sin(twist),
    x: Math.cos(u),
    y: Math.sin(u),
    altitude: 0.2 * Math.sin(2 * u - 0.6) + 0.15 * energy * wave,
  };
}
export function bandEdge(u, v, energy, phase, depth = 0) {
  const basis = section(u, energy, phase);
  return project(basis, basis.width * v, depth);
}
function project(basis, span, depth) {
  const r = 1 + span * basis.c - depth * basis.s;
  const h = basis.altitude + span * basis.s + depth * basis.c;
  const x = 1.18 * r * basis.x,
    y = r * basis.y;
  const up = 0.48 * y + 0.87727 * h;
  const z = 0.87727 * y - 0.48 * h;
  const magnification = 1 / (1 - 0.093 * z);
  return [(x + 0.13 * up) * magnification, (up - 0.13 * x) * magnification, z];
}

// The opposite sample lies exactly half a cross section away. A fine rolled
// return and a broad face share the same tangent at their meeting point.
const profile = [];
for (const side of [1, -1]) {
  for (let j = 0; j < 10; j++) {
    const v = (j / 5 - 1) * side;
    const dome = 1 - v * v;
    profile.push([v, 0, side * (radius + 0.022 * dome * dome), 0.356 * v * dome, side]);
  }
  for (let j = 0; j < 8; j++) {
    const a = Math.PI * (0.5 - j / 8);
    const face = Math.cos(a) * side,
      normal = Math.sin(a) * side;
    profile.push([side, radius * face, radius * normal, face, normal]);
  }
}

// Small, bounded software surface. Resolve occlusion per pixel and interpolate
// the light, so neither the mesh nor the draw order prints through on the silk.
// Unlike a 3D context, this still works alongside the lens on low GPU budgets.
const stride = 6;
const cache = new WeakMap();
function surface(ctx, w, h, count) {
  let target = cache.get(ctx);
  if (!target || target.w !== w || target.h !== h || target.count !== count) {
    const image = ctx.createImageData(w, h);
    target = {
      w,
      h,
      count,
      image,
      pixels: image.data,
      source: new Uint8ClampedArray(w * h * 4),
      depth: new Float32Array(w * h),
      vertices: new Float32Array((count + 1) * profile.length * stride),
    };
    cache.set(ctx, target);
  }
  target.depth.fill(-Infinity);
  target.pixels.fill(0);
  return target;
}

function triangle({ vertices: v, pixels, depth, w, h }, a, b, c) {
  const x0 = v[a],
    y0 = v[a + 1];
  const x1 = v[b],
    y1 = v[b + 1],
    x2 = v[c],
    y2 = v[c + 1];
  const ax = x1 - x0,
    ay = y1 - y0,
    bx = x2 - x0,
    by = y2 - y0;
  const det = ax * by - ay * bx;
  if (Math.abs(det) < 1e-5) return;
  const minX = Math.max(0, Math.ceil(Math.min(x0, x1, x2)));
  const maxX = Math.min(w - 1, Math.floor(Math.max(x0, x1, x2)));
  const minY = Math.max(0, Math.ceil(Math.min(y0, y1, y2)));
  const maxY = Math.min(h - 1, Math.floor(Math.max(y0, y1, y2)));
  const du = by / det,
    dv = -ay / det;
  for (let y = minY; y <= maxY; y++) {
    let u = ((minX - x0) * by - (y - y0) * bx) / det,
      q = ((y - y0) * ax - (minX - x0) * ay) / det;
    let p = y * w + minX;
    for (let x = minX; x <= maxX; x++, p++, u += du, q += dv) {
      const s = 1 - u - q;
      if (u < -0.00001 || q < -0.00001 || s < -0.00001) continue;
      const z = v[a + 2] * s + v[b + 2] * u + v[c + 2] * q;
      if (z <= depth[p]) continue;
      depth[p] = z;
      const idx = 4 * p;
      // A stationary, barely visible nap. There is no tiled pixel pattern.
      const grain = ((Math.imul(p ^ (p >>> 5), 0x68e31da4) >>> 24) - 128) * 0.025;
      pixels[idx] = v[a + 3] * s + v[b + 3] * u + v[c + 3] * q + grain;
      pixels[idx + 1] = v[a + 4] * s + v[b + 4] * u + v[c + 4] * q + grain;
      pixels[idx + 2] = v[a + 5] * s + v[b + 5] * u + v[c + 5] * q + grain;
      pixels[idx + 3] = 255;
    }
  }
}

// Only simultaneous measured energy warms the fold. Separate attacks and
// release tails must never count as two people talking at once.
export function overlapLevel(input, output) {
  return input > 0.39 && output > 0.22 ? clamp((Math.min(input, output) - 0.22) * 2.8) : 0;
}
export function paintBand(ctx, width, height, dark, input, output, phase, lift = 1, overlap = 0) {
  const energy = Math.min(1, input + output);
  const w = ctx.canvas.width,
    h = ctx.canvas.height;
  const count = width < 325 ? 134 : 182;
  const buffer = surface(ctx, w, h, count);
  const data = buffer.vertices;
  const step = profile.length * stride;
  const scale = Math.min(w * 0.268, h * 0.414);
  const parked = Math.min(w, h) * 0.449;
  const tip = 0.0698 * (input - output) + 0.165 * Math.sin(lift * Math.PI);
  const cos = Math.cos(tip),
    sin = Math.sin(tip);
  const cx = w * 0.49,
    cy = h * (0.48 + 0.025 * input - 0.015 * output + 0.095 * Math.sin(lift * Math.PI));
  const pose = 0.78 + 0.22 * lift;
  for (let i = 0; i <= count; i++) {
    const u = (i * tau) / count;
    const basis = section(u, energy, phase);
    const sweep = (0.5 + 0.5 * Math.cos(u - phase)) ** 3;
    const f = 3 + 2.98 * Math.sin(u - phase + 0.36 * (input - output));
    const k = Math.floor(f);
    const saturation = clamp(0.7 + 0.08 * sweep + 0.105 * lift + 0.155 * energy);
    const gold = 0.6 * overlap * (0.5 + 0.5 * basis.y * Math.cos(0.12) + 0.5 * basis.x * Math.sin(0.12)) ** 5;
    const cr = blend(blend(211, blend(ramp[k][0], ramp[k + 1][0], f - k), saturation), 255, gold);
    const cg = blend(blend(221, blend(ramp[k][1], ramp[k + 1][1], f - k), saturation), 185, gold);
    const cb = blend(blend(222, blend(ramp[k][2], ramp[k + 1][2], f - k), saturation), 59, gold);
    const meridian = Math.cos(0.5 * u);
    for (let j = 0; j < profile.length; j++) {
      const [v, lateral, depth, nx, nz] = profile[j];
      const [x, y, z] = project(basis, v * (basis.width - radius) + lateral, depth);
      const idx = i * step + j * stride;
      const span = v * (basis.width - radius) + lateral;
      // The same section sits around the handset as a near-circular cuff.
      // The thickness stays visible even at the narrowest part of its twist.
      const ring = parked * (1 + 0.218 * span * basis.c - 0.57 * depth * basis.s);
      data[idx] = blend(w * 0.5 + ring * basis.x, cx + scale * (x * cos - y * sin), lift);
      data[idx + 1] = blend(h * 0.5 + ring * basis.y, cy + scale * (x * sin + y * cos) * pose, lift);
      data[idx + 2] = z;
      const radial = nx * basis.c - nz * basis.s,
        axial = nx * basis.s + nz * basis.c;
      const normalY = radial * basis.y * 0.48 + axial * 0.87727;
      const normalZ = radial * basis.y * 0.87727 - axial * 0.48;
      const incidence = -0.32 * basis.x * radial - 0.71 * normalY + 0.62 * normalZ;
      const near = clamp(0.5 + z * 0.39);
      const nap = v * meridian;
      const sheen = (0.5 + 0.5 * Math.cos(3 * u - 0.7 - phase + 0.65 * nap)) ** 6;
      const fold = 0.94 + 0.055 * nap - 0.072 * v * v;
      const intensity = fold * (0.39 + 0.41 * near + 0.19 * incidence + 0.145 * sheen + 0.19 * energy * sweep);
      const glint = near * (sheen * 30 + 13 * sweep) + 32 * Math.max(0, incidence) ** 4;
      const warmth = 2 + 3 * energy;
      data[idx + 3] = (dark ? 12 : 10) + intensity * cr + glint + warmth * near;
      data[idx + 4] = (dark ? 16 : 15) + intensity * cg + glint;
      data[idx + 5] = (dark ? 23 : 21) + intensity * cb + glint * 0.98;
    }
    if (!i) continue;
    const start = (i - 1) * step;
    for (let j = 0; j < profile.length; j++) {
      const a = start + j * stride,
        b = start + ((j + 1) % profile.length) * stride;
      triangle(buffer, a, b, a + step);
      triangle(buffer, b, b + step, a + step);
    }
  }
  resolveContours(buffer);
  ctx.putImageData(buffer.image, 0, 0);
}

// Reconstruct fractional coverage on both silhouettes and across the
// self-overlap. Interior texels retain their original light and detail.
// Unpremultiply after filtering so the ribbon can float over any background.
function resolveContours({ pixels, source, depth, w, h }) {
  source.set(pixels);
  for (let y = 1; y < h - 1; y++) {
    for (let p = y * w + 1; p < (y + 1) * w - 1; p++) {
      const z = depth[p];
      if (z === -Infinity) {
        if (depth[p - 1] === z && depth[p + 1] === z && depth[p - w] === z && depth[p + w] === z) continue;
      } else if (
        Math.abs(z - depth[p - 1]) < 0.28 &&
        Math.abs(z - depth[p + 1]) < 0.28 &&
        Math.abs(z - depth[p - w]) < 0.28 &&
        Math.abs(z - depth[p + w]) < 0.28
      )
        continue;
      let alpha = 0,
        r = 0,
        g = 0,
        b = 0;
      for (let v = -1; v <= 1; v++)
        for (let u = -1; u <= 1; u++) {
          const i = (p + v * w + u) * 4;
          if (!source[i + 3]) continue;
          const weight = (u === 0 ? 2 : 1) * (v === 0 ? 2 : 1);
          alpha += weight;
          r += weight * source[i];
          g += weight * source[i + 1];
          b += weight * source[i + 2];
        }
      if (!alpha) continue;
      const offset = 4 * p;
      pixels[offset] = r / alpha;
      pixels[offset + 1] = g / alpha;
      pixels[offset + 2] = b / alpha;
      pixels[offset + 3] = (255 * alpha) / 16;
    }
  }
}

// RMS is measured in the audio path. The renderer only sees two short-lived
// scalar envelopes. Quiet rooms and a text-only turn don't run an animation.
export function signalLevel(rms) {
  if (!(rms > 0) || !Number.isFinite(rms)) return 0;
  return clamp((20 * Math.log10(rms) + 53) / 39);
}
export function response(previous, sample, dt) {
  const seconds = sample > previous ? 0.048 : 0.155;
  const value = blend(previous, sample, 1 - Math.exp(-dt / seconds));
  return value < 0.004 ? 0 : value;
}

export function voiceBand(canvas, signal) {
  const ctx = canvas?.getContext('2d');
  if (!ctx) return null;
  const quiet = matchMedia('(prefers-reduced-motion: reduce)');
  let input = 0,
    output = 0,
    target = 0,
    heard = 0,
    phase = 0,
    overlap = 0;
  let analyser,
    samples,
    playing = false,
    pending = 0,
    last = 0;
  const cradle = canvas.closest('.voice-cradle');
  let width = 0,
    height = 0,
    live = false,
    lift = 0,
    from = 0,
    to = 0,
    change = 0;
  let landing;
  function move() {
    // Reduce Motion changes the pose immediately and freezes the lighting.
    const destination = live ? 1 : 0;
    if (cradle) {
      cradle.dataset.raised = String(!!destination);
      cradle.setAttribute(
        'aria-label',
        live ? 'End voice and return to the Director' : playing ? 'Interrupt reply' : 'Start voice',
      );
    }
    if (destination === to) return;
    from = lift;
    to = destination;
    change = performance.now();
    if (quiet.matches) {
      lift = to;
      paint();
    } else schedule();
  }
  function settle(now) {
    if (lift === to) return;
    const t = clamp((now - change) / (to ? 480 : 360));
    // A small overshoot on release, followed by a single soft landing.
    const eased = to ? 1 + (t - 1) ** 2 * (2.38 * (t - 1) + 1.38) : t * t * (3 - 2 * t);
    lift = t === 1 ? to : blend(from, to, eased);
  }
  function paint() {
    if (!width || !height || signal.aborted) return;
    paintBand(
      ctx,
      width,
      height,
      document.documentElement.dataset.theme === 'dark',
      input,
      output,
      phase,
      lift,
      overlap,
    );
    const depth = clamp(lift);
    canvas.style.setProperty('--lift', depth.toFixed(3));
    if (lift === 0 && landing) {
      const done = landing;
      landing = undefined;
      done();
    }
  }
  function resize() {
    width = canvas.clientWidth;
    height = canvas.clientHeight;
    if (!width || !height) return;
    const ratio = Math.min(2.5, Math.max(2, window.devicePixelRatio || 1), 920 / width);
    canvas.width = Math.round(width * ratio);
    canvas.height = Math.round(height * ratio);
    ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
    paint();
  }
  function schedule() {
    if (!pending && !document.hidden && !signal.aborted && !quiet.matches)
      pending = requestAnimationFrame(tick);
  }
  function sampleOutput() {
    if (!playing || !analyser) return 0;
    analyser.getFloatTimeDomainData(samples);
    let sum = 0;
    for (const n of samples) sum += n * n;
    samples.fill(0);
    return signalLevel(Math.sqrt(sum / samples.length));
  }
  function tick(now) {
    pending = 0;
    if (signal.aborted || quiet.matches || document.hidden) return;
    const elapsed = now - last;
    if (elapsed < 31) return schedule();
    last = now;
    const dt = Math.min(70, elapsed) / 1000;
    if (now - heard >= 140) target = 0;
    const wasMoving = input || output || overlap || lift !== to;
    settle(now);
    input = response(input, target, dt);
    const rawOutput = sampleOutput();
    output = response(output, rawOutput, dt);
    overlap = response(overlap, overlapLevel(target, rawOutput), dt * 1.3);
    phase = (phase + (input - output) * 4.4 * dt) % tau;
    if (input || output || wasMoving) paint();
    if (input || output || overlap || target || playing || lift !== to) schedule();
  }
  function reset() {
    cancelAnimationFrame(pending);
    pending = last = target = input = output = overlap = 0;
    move();
    lift = to;
    paint();
    if (playing || lift !== to) schedule();
  }
  const bounds = new ResizeObserver(resize);
  bounds.observe(canvas);
  const theme = new MutationObserver(paint);
  theme.observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] });
  quiet.addEventListener('change', reset, { signal });
  document.addEventListener('visibilitychange', reset, { signal });
  signal.addEventListener(
    'abort',
    () => {
      bounds.disconnect();
      theme.disconnect();
      cancelAnimationFrame(pending);
      analyser?.disconnect();
      samples?.fill(0);
    },
    { once: true },
  );
  resize();
  return {
    // This pass-through observes the actual speaker mix, including scheduled
    // audio and silent gaps. Receiving a packet is not equivalent to hearing it.
    attach(context) {
      analyser?.disconnect();
      analyser = context.createAnalyser();
      analyser.fftSize = 2048;
      samples = new Float32Array(analyser.fftSize);
      analyser.connect(context.destination);
      return analyser;
    },
    hear(rms) {
      target = signalLevel(rms);
      heard = performance.now();
      if (target || input) schedule();
    },
    capture(value) {
      live = value;
      if (!live) {
        target = input = overlap = 0;
      }
      move();
    },
    land(callback) {
      if (!lift || document.hidden || quiet.matches) return false;
      landing = callback;
      schedule();
      return true;
    },
    speak(value) {
      playing = value;
      move();
      if (playing || output) schedule();
    },
    interrupt() {
      playing = false;
      output = 0;
      move();
      paint();
    },
  };
}

// One cached, still projection per appearance. A refreshed office may replace
// the button, but it must not start an animation or acquire a media stream.
export function installPhoneRims(app) {
  const stamps = new Map();
  function refresh() {
    const surface = app.querySelector('.call-border');
    if (!surface) return;
    const dark = document.documentElement.dataset.theme === 'dark';
    if (surface.dataset.shade === String(dark)) return;
    const ctx = surface.getContext('2d');
    if (!ctx) return;
    if (!stamps.has(dark)) {
      paintBand(ctx, 76, 76, dark, 0, 0, 0, 0);
      stamps.set(dark, ctx.getImageData(0, 0, surface.width, surface.height));
    } else ctx.putImageData(stamps.get(dark), 0, 0);
    surface.dataset.shade = String(dark);
  }
  new MutationObserver(refresh).observe(app, { childList: true, subtree: true });
  new MutationObserver(refresh).observe(document.documentElement, {
    attributes: true,
    attributeFilter: ['data-theme'],
  });
  refresh();
}

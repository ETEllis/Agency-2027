// Glisse 1.0.4 (MIT) · Kelvin Zhang · see glisse-LICENSE.txt · scripts/studio-optics

// src/internal/spring.ts
var moving = /* @__PURE__ */ new Set();
var followers = /* @__PURE__ */ new Set();
var waiting = /* @__PURE__ */ new Set();
var ticking = false;
var stirred = -Infinity;
var springing = () => moving.size + followers.size > 0 && within(stirred, 250);
function within(since, span) {
  const ago = Date.now() - since;
  return ago >= 0 && ago < span;
}
var frame = 0;
var last = 0;
function advance(s, dt) {
  const x = s.value - s.target;
  const v = s.velocity;
  const half = s.damping / 2;
  const discriminant = half * half - s.stiffness;
  if (Math.abs(discriminant) < 1e-4) {
    const decay = Math.exp(-half * dt);
    const b = v + half * x;
    s.value = s.target + decay * (x + b * dt);
    s.velocity = decay * (v - half * b * dt);
  } else if (discriminant > 0) {
    const root = Math.sqrt(discriminant);
    const r1 = -half + root;
    const r2 = -half - root;
    const a = (v - r2 * x) / (r1 - r2);
    const b = x - a;
    s.value = s.target + a * Math.exp(r1 * dt) + b * Math.exp(r2 * dt);
    s.velocity = a * r1 * Math.exp(r1 * dt) + b * r2 * Math.exp(r2 * dt);
  } else {
    const omega = Math.sqrt(-discriminant);
    const decay = Math.exp(-half * dt);
    const cos = Math.cos(omega * dt);
    const sin = Math.sin(omega * dt);
    s.value = s.target + decay * (x * cos + (v + half * x) / omega * sin);
    s.velocity = decay * (v * cos - (half * v + s.stiffness * x) / omega * sin);
  }
}
function tick(time) {
  frame = 0;
  stirred = Date.now();
  const dt = Math.min(0.1, Math.max(0, (time - last) / 1e3));
  last = time;
  ticking = true;
  for (const s of moving) {
    advance(s, dt);
    if (Math.abs(s.value - s.target) < 1e-4 && Math.abs(s.velocity) < 1e-3) {
      s.value = s.target;
      s.velocity = 0;
      moving.delete(s);
    }
    s.paint(s.value);
  }
  for (const step of followers) if (!step(dt)) followers.delete(step);
  ticking = false;
  const paints = [...waiting];
  waiting.clear();
  for (const paint of paints) paint();
  if (moving.size + followers.size && !frame) frame = requestAnimationFrame(tick);
}
function run() {
  stirred = Date.now();
  if (frame) return;
  if (!ticking) last = Number(document.timeline?.currentTime ?? performance.now());
  frame = requestAnimationFrame(tick);
}
function prefersReducedMotion() {
  return matchMedia("(prefers-reduced-motion: reduce)").matches;
}
function createSpring(value, stiffness, damping, paint) {
  const s = { value, target: value, velocity: 0, stiffness, damping, paint };
  return {
    paint: () => paint(s.value),
    velocity: () => s.velocity,
    set(target, instant = false, velocity) {
      s.target = target;
      if (velocity !== void 0) s.velocity = velocity;
      if (instant || document.hidden || prefersReducedMotion()) {
        s.value = target;
        s.velocity = 0;
        moving.delete(s);
        paint(target);
        return;
      }
      moving.add(s);
      run();
    },
    tune(nextStiffness, nextDamping) {
      s.stiffness = nextStiffness;
      s.damping = nextDamping;
    },
    stop: () => {
      moving.delete(s);
    }
  };
}

// src/internal/svg.ts
var SVG = "http://www.w3.org/2000/svg";
var defs;
function svg(name, attributes) {
  const element = document.createElementNS(SVG, name);
  for (const [key, value] of Object.entries(attributes)) element.setAttribute(key, String(value));
  return element;
}
function container() {
  if (defs?.isConnected) return defs;
  const root = svg("svg", { width: 0, height: 0, "aria-hidden": "true" });
  root.style.cssText = "position:absolute;pointer-events:none";
  defs = svg("defs", {});
  root.append(defs);
  document.body.append(root);
  return defs;
}

// src/internal/lens.ts
var DARK = { angle: 45, glow: 0.4, spread: 0.5, glowPower: 1.5, edge: 0.5, edgeWidth: 2, edgePower: 1.5 };
var LIGHT = { angle: 30, glow: 0.4, spread: 0.5, glowPower: 2, edge: 0.5, edgeWidth: 1.5, edgePower: 1 };
var clamp = (value, min, max) => Math.min(max, Math.max(min, value));
var erf = (x) => Math.tanh(1.7724538509 * x);
function squarer(x, y, radius, exponent, edge) {
  const most = Math.max(x, y);
  const across = x / most;
  const down = y / most;
  const level = most * (across ** exponent + down ** exponent) ** (1 / exponent);
  const nx = across ** (exponent - 1);
  const ny = down ** (exponent - 1);
  const length = Math.hypot(nx, ny);
  const slope2 = length / (level / most) ** (exponent - 1);
  const depth = radius - level;
  const eased = depth > 0 ? slope2 + (1 - slope2) * depth / radius : slope2;
  edge.distance = -Math.min(radius, depth / eased);
  edge.x = nx / length;
  edge.y = ny / length;
}
function edgeOf(x, y, halfWidth, halfHeight, radius, exponent, edge) {
  const qx = Math.abs(x) - halfWidth + radius;
  const qy = Math.abs(y) - halfHeight + radius;
  if (qx > 0 && qy > 0) {
    if (exponent === 2 || radius <= 0) {
      const length = Math.hypot(qx, qy);
      edge.distance = length - radius;
      edge.x = qx / length;
      edge.y = qy / length;
    } else squarer(qx, qy, radius, exponent, edge);
  } else if (qx > qy) {
    edge.distance = qx - radius;
    edge.x = 1;
    edge.y = 0;
  } else {
    edge.distance = qy - radius;
    edge.x = 0;
    edge.y = 1;
  }
}
var measured = { distance: 0, x: 0, y: 0 };
function distance(x, y, halfWidth, halfHeight, radius, exponent = 2) {
  if (exponent !== 2) {
    edgeOf(x, y, halfWidth, halfHeight, radius, exponent, measured);
    return measured.distance;
  }
  const qx = Math.abs(x) - halfWidth + radius;
  const qy = Math.abs(y) - halfHeight + radius;
  return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - radius;
}
function arc(sag, half) {
  const radius = (half * half + sag * sag) / (2 * sag);
  let sum2 = 0;
  for (let i = 0; i <= 200; i++) {
    const x = i / 200 * half;
    const slope2 = x / Math.sqrt(radius * radius - x * x);
    sum2 += i === 0 || i === 200 ? slope2 / 2 : slope2;
  }
  const mean = sum2 / 200;
  return { radius, scale: mean > 0 ? 0.5 / mean : 1 };
}
var slope = (x, { radius, scale }) => {
  const inside = Math.min(x, 0.999 * radius);
  return inside / Math.sqrt(radius * radius - inside * inside) * scale;
};
var BEZEL = (() => {
  const samples = new Float32Array(256);
  let most = 0;
  for (let i = 0; i < samples.length; i++) {
    const t = Math.max(4e-3, i / (samples.length - 1));
    const surface = (1 - (1 - t) ** 4) ** 0.25;
    const incident = Math.atan((1 - t) ** 3 / surface ** 3);
    const refracted = Math.asin(Math.sin(incident) / 1.5);
    samples[i] = Math.tan(incident - refracted) * (0.6 + surface);
    most = Math.max(most, samples[i]);
  }
  return samples.map((sample) => sample / most);
})();
var quarter = (t) => 1 - Math.sqrt((2 - t) * t);
function bezel(t) {
  const at = clamp(t, 0, 1) * (BEZEL.length - 1);
  const lower = Math.floor(at);
  const a = BEZEL[lower];
  return a + (BEZEL[Math.min(lower + 1, BEZEL.length - 1)] - a) * (at - lower);
}
function depthOf({ width, height }, options) {
  const depth = options.depth * (options.relative ? Math.min(width, height) : 1);
  return options.maxDepth === void 0 ? depth : Math.min(depth, options.maxDepth);
}
function puller(shape, options) {
  const halfWidth = shape.width / 2;
  const halfHeight = shape.height / 2;
  const radius = clamp(shape.radius, 0, Math.min(halfWidth, halfHeight));
  const exponent = shape.exponent ?? 2;
  const depth = depthOf(shape, options);
  if (options.bezel || options.curves) {
    const side = Math.min(shape.width, shape.height);
    const curves = options.curves?.map(([by, deep]) => [by, deep * side]);
    const edge = curves?.reduce((sum2, [by]) => sum2 + by, 0) ?? 1;
    const bend = curves ? (inside) => curves.reduce((sum2, [by, deep]) => sum2 + (inside < deep ? by * quarter(inside / deep) : 0), 0) / edge : (inside) => bezel(inside / depth);
    const reach2 = curves ? Math.max(...curves.map(([, deep]) => deep)) : depth;
    const round = clamp(Math.max(radius, curves ? 0 : depth), 0, Math.min(halfWidth, halfHeight));
    return (x, y, pull) => {
      pull.edge = distance(x, y, halfWidth, halfHeight, radius, exponent);
      pull.x = pull.y = pull.amount = 0;
      if (pull.edge >= 0 || reach2 <= 0 || -pull.edge >= reach2) return;
      const qx = Math.abs(x) - halfWidth + round;
      const qy = Math.abs(y) - halfHeight + round;
      if (qx > 0 && qy > 0) {
        const most = Math.max(qx, qy);
        const towardsX = exponent === 2 ? qx : (qx / most) ** (exponent - 1);
        const towardsY = exponent === 2 ? qy : (qy / most) ** (exponent - 1);
        const length = Math.hypot(towardsX, towardsY);
        pull.x = Math.sign(x) * towardsX / length;
        pull.y = Math.sign(y) * towardsY / length;
      } else if (qx > qy) pull.x = Math.sign(x);
      else pull.y = Math.sign(y);
      const amount = bend(-pull.edge);
      if (amount < 0) {
        pull.x = -pull.x;
        pull.y = -pull.y;
      }
      pull.amount = Math.abs(amount);
    };
  }
  const dome = options.dome * (options.relative ? Math.min(shape.width, shape.height) : 1);
  const { splay } = options;
  const innerWidth = Math.max(0, halfWidth - depth);
  const innerHeight = Math.max(0, halfHeight - depth);
  const innerRadius = clamp(radius, 0, Math.min(innerWidth, innerHeight));
  const ramp = depth > 0 ? 1 / (depth * Math.SQRT2) : 1e6;
  const sag = Math.max(0.01, Math.min(dome, Math.min(halfWidth, halfHeight) - 1));
  const across = dome > 0 ? arc(sag, halfWidth) : null;
  const down = dome > 0 ? arc(sag, halfHeight) : null;
  const reach = 0.5 * Math.min(halfWidth, halfHeight);
  return (x, y, pull) => {
    pull.edge = distance(x, y, halfWidth, halfHeight, radius, exponent);
    pull.x = pull.y = pull.amount = 0;
    if (pull.edge >= 0) return;
    const ax = Math.abs(x);
    const ay = Math.abs(y);
    let dx = across ? Math.sign(x) * slope(ax, across) : clamp(x / halfWidth, -1, 1);
    let dy = down ? Math.sign(y) * slope(ay, down) : clamp(y / halfHeight, -1, 1);
    if (splay < 1 && reach > 0) {
      const keepX = Math.max(0, 1 - (halfHeight - ay) / reach) * (1 - splay);
      const keepY = Math.max(0, 1 - (halfWidth - ax) / reach) * (1 - splay);
      if (keepX > 1e-3 || keepY > 1e-3) {
        const before = Math.hypot(dx, dy);
        dx *= 1 - keepX;
        dy *= 1 - keepY;
        const after = Math.hypot(dx, dy);
        if (after > 1e-3) {
          dx *= before / after;
          dy *= before / after;
        }
      }
    }
    pull.x = dx;
    pull.y = dy;
    pull.amount = 0.5 * (1 + erf(distance(x, y, innerWidth, innerHeight, innerRadius, exponent) * ramp));
  };
}
var bends = ({ edge, amount }) => Math.min(1, amount * 20, -edge);
var TURN = Math.PI / 12;
function fringeAt(x, y, shape, depth) {
  edgeOf(x, y, shape.width / 2, shape.height / 2, shape.radius, shape.exponent ?? 2, measured);
  const { distance: edge } = measured;
  if (edge >= 0 || -edge >= depth) return [0, 0];
  const amount = 1 + edge / depth;
  const way = Math.PI / 2 - Math.atan2(Math.sign(y) * measured.y, Math.sign(x) * measured.x) + TURN;
  return [Math.cos(way) * amount, Math.sin(way) * amount];
}
var furthest = ({ bend, apart, steps }) => bend + Math.max(...steps) * apart + 1;
function lensMap(shape, options, light, density, rays) {
  const { width, height } = shape;
  const halfWidth = width / 2;
  const halfHeight = height / 2;
  const columns = Math.max(1, Math.round(width * density));
  const rows = Math.max(1, Math.round(height * density));
  const pullAcross = new Uint8ClampedArray(columns * rows * 4);
  const pullDown = new Uint8ClampedArray(columns * rows * 4);
  const caught = new Uint8ClampedArray(columns * rows * 4);
  const shapeMask = new Uint8ClampedArray(columns * rows * 4);
  const grey = (data, i, value, alpha = 255) => {
    data[i] = data[i + 1] = data[i + 2] = value;
    data[i + 3] = alpha;
  };
  const rayMaps = rays?.steps.map(() => [new Uint8ClampedArray(columns * rows * 4), new Uint8ClampedArray(columns * rows * 4)]);
  const most = rays ? furthest(rays) : 1;
  const fringeDepth = (options.fringe?.[1] ?? 0) * Math.min(width, height);
  const pullAt = puller(shape, options);
  const pull = { edge: 0, x: 0, y: 0, amount: 0 };
  const cos = Math.cos(light.angle * Math.PI / 180);
  const sin = Math.sin(light.angle * Math.PI / 180);
  const glowStart = (1 - light.spread) * Math.SQRT2;
  const glowRange = light.spread * Math.SQRT2;
  for (let row = 0; row < rows; row++) {
    for (let column = 0; column < columns; column++) {
      const i = (row * columns + column) * 4;
      const x = (column + 0.5) / columns * width - halfWidth;
      const y = (row + 0.5) / rows * height - halfHeight;
      pullAt(x, y, pull);
      const { edge, amount: falloff } = pull;
      const inside = Math.round(255 * clamp(-edge, 0, 1));
      if (edge >= 0) {
        grey(shapeMask, i, 0, inside);
        grey(pullAcross, i, 128);
        grey(pullDown, i, 128);
        grey(caught, i, 128, 0);
        rayMaps?.forEach((maps) => maps.forEach((data) => grey(data, i, 128)));
        continue;
      }
      grey(shapeMask, i, Math.round(255 * falloff), inside);
      grey(pullAcross, i, Math.round((0.5 - 0.5 * pull.x * falloff) * 255));
      grey(pullDown, i, Math.round((0.5 - 0.5 * pull.y * falloff) * 255));
      const facing = Math.abs(clamp(x / halfWidth, -1, 1) * cos + clamp(y / halfHeight, -1, 1) * sin);
      const glow = glowRange > 1e-3 ? light.glow * clamp((facing - glowStart) / glowRange, 0, 1) ** light.glowPower * falloff : 0;
      const rim = light.edge * Math.max(0, 1 + edge / light.edgeWidth) * facing ** light.edgePower;
      const amount = Math.min(1, glow + rim);
      let changed = bends(pull);
      if (rays) {
        const split = fringeAt(x, y, shape, fringeDepth);
        rayMaps.forEach((maps, n) => {
          const go = (axis, at, half, pulled) => {
            const to = at - pulled * falloff * rays.bend + split[axis] * rays.steps[n] * rays.apart + rays.from[n][axis];
            const kept = clamp(to, Math.min(at, rays.room - half), Math.max(at, half - rays.room));
            grey(maps[axis], i, Math.round((0.5 + 0.5 * (kept - at) / most) * 255));
          };
          go(0, x, halfWidth, pull.x);
          go(1, y, halfHeight, pull.y);
        });
        changed = Math.max(changed, Math.min(1, Math.hypot(...split) * 20, -edge));
      }
      grey(caught, i, Math.round(127 * amount + 128), Math.round(255 * changed));
    }
  }
  return { columns, rows, across: pullAcross, down: pullDown, light: caught, shape: shapeMask, rays: rayMaps };
}
var encoded = /* @__PURE__ */ new Map();
function encode(key, draw) {
  const cached = encoded.get(key);
  if (cached) return cached;
  const map = draw();
  const canvas = document.createElement("canvas");
  canvas.width = map.columns;
  canvas.height = map.rows;
  const context = canvas.getContext("2d", { willReadFrequently: true });
  if (!context) return null;
  const image = context.createImageData(map.columns, map.rows);
  const png = (data) => {
    image.data.set(data);
    context.putImageData(image, 0, 0);
    return canvas.toDataURL();
  };
  const result = {
    across: png(map.across),
    down: png(map.down),
    light: png(map.light),
    shape: png(map.shape),
    rays: map.rays?.map(([across, down]) => [png(across), png(down)])
  };
  encoded.set(key, result);
  return result;
}
var CHANNELS = ["1 0 0 0 0  0 0 0 0 0  0 0 0 0 0", "0 0 0 0 0  0 1 0 0 0  0 0 0 0 0", "0 0 0 0 0  0 0 0 0 0  0 0 1 0 0"];
var CORNERS = [1, 3, 0, 2];
var STEPS = [-3, -2, -1, 0, 1, 2, 3];
var SPECTRUM = [
  [0, 0, 0, 0.27, 0.12, 0.24, 0.37],
  [0, 0.08, 0.16, 0.52, 0.16, 0.08, 0],
  [0.37, 0.24, 0.12, 0.27, 0, 0, 0]
];
var matrix = (input, values, result) => svg("feColorMatrix", { in: input, type: "matrix", values, result });
var sum = (a, b, k2, k3, result) => svg("feComposite", { in: a, in2: b, operator: "arithmetic", k2, k3, result });
function spread(k) {
  return [
    ...CHANNELS.map((channel, i) => matrix(`ray-${k}-${i}`, `${channel}  0 0 0 0.3333 0`, `light-${k}-${i}`)),
    sum(`light-${k}-0`, `light-${k}-1`, 1, 1, `light-${k}-01`),
    sum(`light-${k}-01`, `light-${k}-2`, 1, 1, `spread-${k}`),
    matrix(`spread-${k}`, "3 0 0 0 0  0 3 0 0 0  0 0 3 0 0  0 0 0 1 0", `bent-${k}`)
  ];
}
function blended(k) {
  const steps = STEPS.map((_, n) => {
    const row = (i) => `${[0, 1, 2].map((c) => c === i ? SPECTRUM[i][n] : 0).join(" ")} 0 0`;
    return matrix(`of-${k}-${n}`, `${row(0)}  ${row(1)}  ${row(2)}  0 0 0 0 1`, `share-${k}-${n}`);
  });
  let at = `share-${k}-0`;
  for (let n = 1; n < STEPS.length; n++) {
    steps.push(sum(at, `share-${k}-${n}`, 1, 1, `shares-${k}-${n}`));
    at = `shares-${k}-${n}`;
  }
  return [...steps, svg("feComposite", { in: at, in2: `of-${k}-${STEPS.indexOf(0)}`, operator: "in", result: `bent-${k}` })];
}
function inked(k, page) {
  const white = page === "light" ? 1 : 0;
  const steps = [];
  const own = (i) => [0, 1, 2].map((r) => r === i ? `${[0, 1, 2].map((c) => c === i ? white ? -1 : 1 : 0).join(" ")} 0 ${white}` : "0 0 0 0 0").join("  ") + "  0 0 0 1 0";
  CHANNELS.forEach((_, i) => {
    const ray = `ray-${k}-${i}`;
    steps.push(
      // How much it covers, as an opaque grey, to find the most.
      matrix(ray, "0 0 0 1 0  0 0 0 1 0  0 0 0 1 0  0 0 0 0 1", `cover-${k}-${i}`),
      // Its coverage alone.
      matrix(ray, "0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 1 0", `covers-${k}-${i}`),
      // What its colour gives over black, or takes from white.
      matrix(ray, own(i), `inks-${k}-${i}`)
    );
  });
  steps.push(
    svg("feBlend", { in: `cover-${k}-0`, in2: `cover-${k}-1`, mode: "lighten", result: `most-${k}-01` }),
    svg("feBlend", { in: `most-${k}-01`, in2: `cover-${k}-2`, mode: "lighten", result: `most-${k}` }),
    matrix(`most-${k}`, `0 0 0 0 ${white}  0 0 0 0 ${white}  0 0 0 0 ${white}  1 0 0 0 0`, `inked-${k}`)
  );
  let at = `inked-${k}`;
  CHANNELS.forEach((_, i) => {
    const [gain, loss] = white ? [`covers-${k}-${i}`, `inks-${k}-${i}`] : [`inks-${k}-${i}`, `covers-${k}-${i}`];
    steps.push(
      sum(at, gain, i === 0 ? 0.5 : 1, 0.5, `inked-${k}-${i}a`),
      sum(`inked-${k}-${i}a`, loss, 1, -0.5, `inked-${k}-${i}b`)
    );
    at = `inked-${k}-${i}b`;
  });
  const double = svg("feComponentTransfer", { in: at, result: `bent-${k}` });
  double.append(svg("feFuncA", { type: "linear", slope: 2, intercept: 0 }));
  steps.push(double);
  return steps;
}
function graph(lenses, box, standIn) {
  const unit = box ? "objectBoundingBox" : "userSpaceOnUse";
  const filter = svg("filter", { filterUnits: unit, primitiveUnits: unit, "color-interpolation-filters": "sRGB" });
  if (box) {
    for (const [key, value] of Object.entries({ x: 0, y: 0, width: 1, height: 1 })) filter.setAttribute(key, String(value));
  }
  const single = lenses.length === 1;
  const parts = lenses.map(({ maps, shine, blur, evenly, ink }, k) => {
    const merged = (name) => single ? name : `${name}-${k}`;
    const image = (href, result) => svg("feImage", { href, preserveAspectRatio: "none", result });
    const fringed = maps.rays;
    const boxed = [
      ...fringed ? [] : [image(maps.across, `across-${k}`), image(maps.down, `down-${k}`)],
      image(maps.light, merged("raw")),
      svg("feFlood", { "flood-color": "rgb(128, 128, 128)", result: `neutral-${k}` })
    ];
    if (standIn) boxed.push(image(maps.shape, merged("shape")));
    filter.append(...boxed);
    for (const pull of fringed ? [] : ["across", "down"]) {
      const half = svg("feComponentTransfer", { in: `${pull}-grey-${k}`, result: `${pull}-pull-${k}` });
      half.append(svg("feFuncA", { type: "linear", slope: 0, intercept: 0.5 }));
      filter.append(svg("feComposite", { in: `${pull}-${k}`, in2: `neutral-${k}`, operator: "over", result: `${pull}-grey-${k}` }), half);
    }
    const taps = !ink || !evenly || box || devicePixelRatio >= 1.5 ? [0] : [-1, 1];
    let soften;
    if (blur && fringed) {
      soften = svg("feGaussianBlur", { in: "SourceGraphic", result: `soft-${k}` });
      filter.append(soften);
    }
    const rays = (fringed ? [] : CHANNELS).map((_, i) => {
      const passes = taps.map((_2, n) => {
        const tap = taps.length > 1 ? `-${n}` : "";
        const across = svg("feDisplacementMap", {
          in: "SourceGraphic",
          in2: `across-pull-${k}`,
          xChannelSelector: "R",
          yChannelSelector: "A",
          result: `across-${k}-${i}${tap}`
        });
        const down = svg("feDisplacementMap", {
          in: `across-${k}-${i}${tap}`,
          in2: `down-pull-${k}`,
          xChannelSelector: "A",
          yChannelSelector: "R",
          result: `ray-${k}-${i}${tap}`
        });
        boxed.push(across);
        filter.append(across, down);
        return [across, down];
      });
      for (let n = 1; n < passes.length; n++) {
        const before = n > 1 ? `ray-${k}-${i}-to-${n - 1}` : `ray-${k}-${i}-0`;
        const result = n < passes.length - 1 ? `ray-${k}-${i}-to-${n}` : `ray-${k}-${i}`;
        filter.append(sum(before, `ray-${k}-${i}-${n}`, n / (n + 1), 1 / (n + 1), result));
      }
      return passes;
    });
    const fringes = (fringed ?? []).map((ways, n) => {
      ["across", "down"].forEach((way, axis) => {
        const name = `${way}-${k}-${n}`;
        const map = image(ways[axis], name);
        const half = svg("feComponentTransfer", { in: `${name}-grey`, result: `${name}-pull` });
        half.append(svg("feFuncA", { type: "linear", slope: 0, intercept: 0.5 }));
        boxed.push(map);
        filter.append(map, svg("feComposite", { in: name, in2: `neutral-${k}`, operator: "over", result: `${name}-grey` }), half);
      });
      const along = svg("feDisplacementMap", {
        in: soften ? `soft-${k}` : "SourceGraphic",
        in2: `across-${k}-${n}-pull`,
        xChannelSelector: "R",
        yChannelSelector: "A",
        result: `along-${k}-${n}`
      });
      const down = svg("feDisplacementMap", { in: `along-${k}-${n}`, in2: `down-${k}-${n}-pull`, xChannelSelector: "A", yChannelSelector: "R", result: `of-${k}-${n}` });
      boxed.push(along);
      filter.append(along, down);
      return [along, down];
    });
    filter.append(...fringed ? blended(k) : ink ? inked(k, ink) : spread(k));
    if (blur && !fringed) {
      soften = svg("feGaussianBlur", { in: `bent-${k}`, result: `soft-${k}` });
      const weight = image(maps.shape, `weight-${k}`);
      boxed.push(weight);
      filter.append(
        weight,
        svg("feColorMatrix", { in: `weight-${k}`, type: "matrix", values: `0 0 0 0 0  0 0 0 0 0  0 0 0 0 0  ${evenly ? 24 : 1} 0 0 0 0`, result: `bends-${k}` }),
        soften,
        svg("feComposite", { in: `soft-${k}`, in2: `bends-${k}`, operator: "in", result: `soft-in-${k}` }),
        svg("feComposite", { in: `bent-${k}`, in2: `bends-${k}`, operator: "out", result: `sharp-${k}` }),
        svg("feComposite", { in: `soft-in-${k}`, in2: `sharp-${k}`, operator: "arithmetic", k2: 1, k3: 1, result: `softened-${k}` })
      );
    }
    const bent = blur && !fringed ? `softened-${k}` : `bent-${k}`;
    let lit = bent;
    let light;
    if (shine > 0) {
      const white = `0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  0 0 1 0 ${-128 / 255}`;
      const add = svg("feComposite", { in: `glint-${k}`, in2: bent, operator: "arithmetic", k2: shine, k3: 1, result: `lit-${k}` });
      filter.append(svg("feColorMatrix", { in: merged("raw"), type: "matrix", values: white, result: `glint-${k}` }), add);
      light = (share) => add.setAttribute("k2", String(shine * share));
      lit = `lit-${k}`;
    } else if (shine < 0) {
      const values = (by) => {
        const row = `0 0 ${by} 0 ${1 - 128 * by / 255}`;
        return `${row}  ${row}  ${row}  0 0 0 0 1`;
      };
      const shade = svg("feColorMatrix", { in: merged("raw"), type: "matrix", values: values(shine), result: `shade-${k}` });
      filter.append(shade, svg("feComposite", { in: `shade-${k}`, in2: bent, operator: "arithmetic", k1: 1, result: `lit-${k}` }));
      light = (share) => shade.setAttribute("values", values(shine * share));
      lit = `lit-${k}`;
    }
    filter.append(svg("feComposite", { in: lit, in2: merged("raw"), operator: "in", result: merged("inside") }));
    return { boxed, rays, fringes, taps, soften, light };
  });
  if (!single) {
    for (const name of ["raw", "inside", ...standIn ? ["shape"] : []]) {
      const merge = svg("feMerge", { result: name });
      lenses.forEach((_, k) => merge.append(svg("feMergeNode", { in: `${name}-${k}` })));
      filter.append(merge);
    }
  }
  filter.append(
    svg("feComposite", { in: "SourceGraphic", in2: "raw", operator: "out", result: "outside" }),
    svg("feComposite", { in: "inside", in2: "outside", operator: "arithmetic", k2: 1, k3: 1, result: "seen" })
  );
  if (standIn) filter.append(svg("feComposite", { in: "seen", in2: "shape", operator: "in" }));
  return { filter, parts };
}
function place(graph2, placed, across, down, box) {
  if (!box) {
    for (const [key, value] of Object.entries({ x: 0, y: 0, width: across, height: down })) {
      graph2.filter.setAttribute(key, String(value));
    }
  }
  placed.forEach((lens, k) => {
    const part = graph2.parts[k];
    const spectrum = [1 + 0.2 * lens.dispersion, 1 + 0.1 * lens.dispersion, 1];
    for (const [passAcross, passDown] of part.fringes) {
      passAcross.setAttribute("scale", String(2 * lens.most));
      passDown.setAttribute("scale", String(2 * lens.most));
    }
    const apart = Math.min(1 / (devicePixelRatio || 1), lens.reach * 0.1);
    part.rays.forEach((passes, i) => {
      passes.forEach(([pullAcross, pullDown], n) => {
        const reach = Math.max(0, lens.reach * spectrum[i] + part.taps[n] * apart);
        pullAcross.setAttribute("scale", String(box ? reach / across : reach));
        pullDown.setAttribute("scale", String(box ? reach / down : reach));
      });
    });
    const blur = Math.max(lens.blur, 0.01);
    part.soften?.setAttribute("stdDeviation", box ? `${blur / across} ${blur / down}` : String(blur));
    part.light?.(lens.light ?? 1);
    const rect = box ? { x: lens.x / across, y: lens.y / down, width: lens.width / across, height: lens.height / down } : { x: lens.x, y: lens.y, width: lens.width, height: lens.height };
    for (const element of part.boxed) {
      for (const [key, value] of Object.entries(rect)) element.setAttribute(key, String(value));
    }
  });
}
var SHAPES = /* @__PURE__ */ new Map([
  ["round", 1],
  ["squircle", 2],
  ["square", Infinity],
  ["bevel", 0],
  ["scoop", -1],
  ["notch", -Infinity]
]);
function squareness(style) {
  const shape = style.getPropertyValue("corner-top-left-shape").trim();
  const named = SHAPES.get(shape);
  if (named !== void 0) return named;
  const k = /^superellipse\(\s*(.+?)\s*\)$/.exec(shape)?.[1];
  if (!k) return 1;
  if (k.endsWith("infinity")) return k.startsWith("-") ? -Infinity : Infinity;
  const value = parseFloat(k);
  return Number.isFinite(value) ? value : 1;
}
var SQUARE = 10;
function shapeOf(glass, style = getComputedStyle(glass)) {
  const width = glass.offsetWidth;
  const height = glass.offsetHeight;
  if (!width || !height) return null;
  const corner = style.borderTopLeftRadius;
  const k = squareness(style);
  const radius = k >= SQUARE ? 0 : Math.min(width / 2, height / 2, corner.endsWith("%") ? Math.min(width, height) * parseFloat(corner) / 100 : parseFloat(corner) || 0);
  return k > 1 && radius > 0 ? { width, height, radius, exponent: 2 ** k } : { width, height, radius };
}
var REFRACTION = "data-glisse-refraction";
var flat = (glass) => glass.closest(`[${REFRACTION}]`)?.getAttribute(REFRACTION) === "off";
function tuning(style, shape, options) {
  const page = parseFloat(style.getPropertyValue("--lg-lens-shine")) || 0;
  const tuned = options.strengthProperty ? parseFloat(style.getPropertyValue(options.strengthProperty)) : NaN;
  const own = page > 0 ? options.darkStrength ?? options.strength : options.strength;
  const strength = Number.isFinite(tuned) ? tuned : own;
  const split = options.dispersionProperty ? parseFloat(style.getPropertyValue(options.dispersionProperty)) : NaN;
  const dispersion = Number.isFinite(split) ? Math.max(0, split) : options.dispersion;
  const reach = strength * (options.bezel ? depthOf(shape, options) : Math.min(shape.width, shape.height));
  return { reach, dispersion, page };
}
function fit(glass, options, sized = glass) {
  const style = getComputedStyle(glass);
  const shape = sized === glass ? shapeOf(glass, style) : shapeOf(sized);
  if (!shape) return null;
  const { width, height, radius } = shape;
  const { reach: bent, dispersion, page } = tuning(style, shape, options);
  const bends2 = !flat(glass);
  const reach = bends2 ? bent : 0;
  const shine = options.paintsLight ? 0 : options.shine === void 0 ? page : Math.sign(page) * options.shine;
  const density = Math.min(devicePixelRatio || 1, 2);
  const theme = page < 0 && !options.paintsLight ? LIGHT : DARK;
  const light = options.edgeWidth === void 0 ? theme : { ...theme, edgeWidth: options.edgeWidth };
  const blur = bends2 ? options.blur ?? 0 : 0;
  const pixel = 1 / (devicePixelRatio || 1);
  const part = (corner) => ((corner + 0.5) / CORNERS.length - 0.5) * pixel;
  const rays = options.fringe && {
    bend: reach / 2,
    apart: bends2 ? options.fringe[0] * Math.min(width, height) * dispersion : 0,
    steps: STEPS,
    from: STEPS.map((step) => bends2 ? [part(Math.abs(step)), part(CORNERS[Math.abs(step)])] : [0, 0]),
    // A pixel, and the blur, see a little past where a ray is from.
    room: pixel + 3 * blur
  };
  const key = [width, height, radius, shape.exponent ?? 2, density, JSON.stringify(light), JSON.stringify(options), JSON.stringify(rays)].join("|");
  const maps = encode(key, () => lensMap(shape, options, light, density, rays));
  const ink = options.ink ? page < 0 ? "light" : "dark" : void 0;
  return maps ? { maps, key: `${key}|${shine}|${ink}`, shine, ink, blur, evenly: !!options.curves, reach, dispersion, most: rays ? furthest(rays) : 0, width, height } : null;
}
var made = 0;
function createBackdropLens(glass, options) {
  const name = `glisse-bend-${made++}`;
  let fitted = null;
  let built = null;
  let key = "";
  let amount = 0;
  let version = 0;
  const draw = () => {
    if (!fitted || !built) return;
    const { width, height, dispersion, blur } = fitted;
    const reach = fitted.reach * amount;
    const most = fitted.most * amount;
    place(built, [{ x: 0, y: 0, width, height, reach, dispersion, most, blur: blur * amount }], width, height, false);
    built.filter.id = `${name}-${++version}`;
    glass.style.setProperty("--lg-filter", `url("#${built.filter.id}")`);
  };
  return {
    update(next) {
      next = Math.round(clamp(next, 0, 1) * 20) / 20;
      if (next === amount) return;
      amount = next;
      draw();
    },
    refit() {
      fitted = fit(glass, options);
      if (!fitted) return;
      if (fitted.key !== key) {
        built?.filter.remove();
        built = graph([{ maps: fitted.maps, shine: 0, blur: fitted.blur, evenly: fitted.evenly }], false, false);
        container().append(built.filter);
        key = fitted.key;
      }
      draw();
    },
    destroy() {
      built?.filter.remove();
      built = null;
      glass.style.removeProperty("--lg-filter");
    }
  };
}
export {
  createBackdropLens,
  createSpring,
  springing
};

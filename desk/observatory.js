(() => {
  'use strict';
  // Three actual sky sectors wrap continuously around the cabin. The pane
  // stays still. Only the latest visible assignment can change camera speed.
  const at = (s, el = document) => el.querySelector(s);
  const motion = matchMedia('(prefers-reduced-motion: reduce)');
  const reducedData = navigator.connection?.saveData === true;
  let paused = false;
  try {
    paused = localStorage.getItem('agency.sky.paused') === 'yes';
  } catch {
    /* session only */
  }
  let image,
    canvas,
    paint,
    host,
    observer,
    area,
    previous = 0,
    elapsed = 0,
    pace = 0.55,
    raf = 0;
  let visible = true;
  const packed = document.currentScript?.src || document.baseURI;
  const sectors = ['Orbit.webp', 'Reach.webp', 'Veil.webp'];
  // Assemble once at native resolution. Each panel feathers through its
  // neighbour, including the last-to-first transition across north.
  async function panorama() {
    const parts = await Promise.all(
      sectors.map(
        (name, index) =>
          new Promise((resolve) => {
            if (reducedData && index) return resolve(null);
            const photo = new Image();
            photo.onload = () => resolve(photo);
            photo.onerror = () => resolve(null);
            photo.src = new URL(name, packed).href;
          }),
      ),
    );
    const tiles = parts.filter(Boolean);
    if (!tiles.length) return null;
    const width = tiles[0].naturalWidth,
      height = tiles[0].naturalHeight;
    const stride = Math.round(0.92 * width);
    const sky = document.createElement('canvas');
    sky.width = stride * tiles.length;
    sky.height = height;
    const c = sky.getContext('2d', { alpha: false });
    if (!c) return null;
    const edge = document.createElement('canvas');
    edge.width = width - stride;
    edge.height = height;
    const fade = edge.getContext('2d');
    const mask = fade.createLinearGradient(0, 0, edge.width, 0);
    mask.addColorStop(0, '#fff0');
    mask.addColorStop(1, '#fff');
    tiles.forEach((panel, i) => {
      const x = i * stride;
      const prev = tiles[(i + tiles.length - 1) % tiles.length];
      c.drawImage(panel, x, 0, width, height);
      c.drawImage(prev, stride, 0, edge.width, height, x, 0, edge.width, height);
      fade.globalCompositeOperation = 'copy';
      fade.drawImage(panel, 0, 0);
      fade.globalCompositeOperation = 'destination-in';
      fade.fillStyle = mask;
      fade.fillRect(0, 0, edge.width, height);
      c.drawImage(edge, x, 0);
    });
    return sky;
  }
  function cameraAt(t) {
    return {
      x: 0.163 + 0.0045 * t + 0.007 * Math.sin(0.23 * t) + 0.0025 * Math.sin(0.61 * t),
      y: 0.524 + 0.057 * Math.sin(0.151 * t - 0.18) + 0.011 * Math.sin(0.53 * t),
      roll: 0.15 * Math.sin(0.128 * t - 0.52) + 0.024 * Math.sin(0.47 * t) + 0.007 * Math.sin(0.97 * t),
    };
  }
  const vertex = `#version 300 es
out vec2 p;
void main(){
    vec2 v=vec2(float((gl_VertexID<<1)&2),float(gl_VertexID&2));
    p=vec2(v.x-.5,.5-v.y)*2.;
    gl_Position=vec4(v*2.-1.,0.,1.);
}`;
  const fragment = `#version 300 es
precision highp float;
in vec2 p;
uniform sampler2D sky;
uniform vec2 travel;
uniform float roll;
uniform float aspect;
uniform float time;
uniform float scale;
uniform float frost;
out vec4 frag;
mat2 rotate(float a) {
  float c=cos(a),s=sin(a);return mat2(c,s,-s,c);
}
float seed(vec2 cell) {
  vec3 p3=fract(vec3(cell.xyx)*vec3(.1031,.1030,.0973));
  p3+=dot(p3,p3.yzx+33.33);
  return fract((p3.x+p3.y)*p3.z);
}
// Each star lies on its own plane in front of the sky. View translation
// is divided by distance, as in a real moving observation point.
float field(vec2 point, float z, float cells, vec2 offset) {
  vec2 pos=(point+offset/z)*cells;
  vec2 cell=floor(pos);
  float h=seed(cell+cells*3.);
  vec2 star=.19+.62*vec2(seed(cell+9.4),seed(cell-21.7));
  vec2 c=(fract(pos)-star)*scale/cells;
  float b=smoothstep(.52,.99,h);
  float r=dot(c,c);
  return b*(.69*exp(-r/(.18+.72*b))+.073*b*exp(-r*.165));
}
vec3 camera(vec3 ray) {
  ray.xy=rotate(roll)*ray.xy;
  ray.yz=rotate(.018*sin(.21*time))*ray.yz;
  return ray;
}
float sq(float x){return x*x;}
float energy(vec3 light){return dot(light,vec3(.23,.66,.11));}
void main(){
  float radius=length(p);
  if (radius>1.) {frag=vec4(.015,.02,.024,1.);return;}
  vec2 radial=p/max(.0001,radius);
  float angle=atan(p.y,p.x);
  float rim=smoothstep(.70,1.,radius);
  float crown=smoothstep(.85,.999,radius);
  // Refraction through a shallow dome and a rapidly changing rounded bevel.
  // A little more curvature at the perimeter separates the color channels.
  vec3 eye=normalize(vec3(.33*p,-1.));
  float slope=.016*radius + .14*rim*rim + .32*pow(radius,27.);
  vec3 normal=normalize(vec3(radial*slope,1.));
  vec3 inside=refract(eye,normal,1./1.49);
  vec3 exitRay=refract(inside,vec3(0.,0.,1.),1.49);
  vec3 ray=camera(exitRay);
  // Each sample is a direction, with heading, bank and elevation measured
  // in the sky's coordinate frame. The glass normal is in cabin space.
  vec2 angular=vec2(atan(ray.x,-ray.z),asin(clamp(ray.y,-1.,1.)));
  vec2 pixelAspect=vec2(1./aspect,1.);
  vec2 base=(vec2(travel.x*3.,travel.y)+angular*1.36)*pixelAspect;
  float glint=energy(texture(sky,base).rgb);
  // Slight internal caustic from the luminance crossing the curved edge.
  float gleam=sin(angle*4.+time*.34+travel.y*7.+roll*5.)*.5+.5;
  float deflection=crown*(.0015*gleam+.008*glint);
  vec2 src=base+pixelAspect*rotate(roll)*radial*deflection;
  vec2 fringe=pixelAspect*rotate(roll)*radial*(.0003+.0024*rim+.0032*crown);
  vec3 light=vec3(texture(sky,src-fringe).r,texture(sky,src).g,texture(sky,src+fringe).b);
  vec2 plane=ray.xy/max(.25,-ray.z)*3.;
  vec2 shift=vec2((travel.x-.163)*6.9+(cos(.09*time)-1.)*.039,
                  (travel.y-.514)*1.58+sin(.14*time)*.052);
  float stars=field(plane, .82, 14.,shift)+.84*field(plane, .43, 8.,shift);
  light+=stars*vec3(.79,.88,.99);
  // The second reflection stays on the inside wall of the pane.
  vec3 reflection=texture(sky,src-pixelAspect*rotate(roll)*radial*(.044+.055*crown)).rgb;
  float surface=smoothstep(.965,1.,radius);
  float edge=exp(-sq((radius-.989)*184.));
  float bead=max(0.,cos(angle+2.18+roll*.84));
  float lip=max(0.,cos(angle-.66+travel.y*.6));
  float inner=pow(bead,7.)+.66*pow(lip,9.);
  vec3 shine=mix(vec3(.6,.78,.91),vec3(.97,.92,.79),lip);
  vec3 glass=light*(1.-.20*rim-.46*surface);
  glass+=reflection*(.05*rim+.46*crown);
  glass+=shine*(.025*rim+.22*inner*crown+.64*edge*(.20+inner));
  glass+=vec3(.39,.59,.7)*frost*(.024+.16*rim);
  glass+=vec3(.17,.34,.55)*pow(max(0.,1.-length(p-vec2(-.53,-.88))*.64),6.);
  // An interior white reflection from the fixed curved cabin, kept out of the center.
  float room=pow(clamp(dot(radial,normalize(vec2(-.64,-.77))),0.,1.),8.);
  float high=exp(-sq((radius-.925+.054*room)*23.));
  glass+=vec3(.78,.9,1.)*(.122*room*high+.035*rim*gleam);
  frag=vec4(glass,1.);
}`;

  function glass(canvas, bitmap) {
    const gl = canvas.getContext('webgl2', {
      alpha: false,
      antialias: false,
      depth: false,
      stencil: false,
      powerPreference: 'low-power',
    });
    if (!gl) return;
    if (gl.getParameter(gl.MAX_TEXTURE_SIZE) < bitmap.width) return;
    const program = gl.createProgram();
    for (const [type, source] of [
      [gl.VERTEX_SHADER, vertex],
      [gl.FRAGMENT_SHADER, fragment],
    ]) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(shader));
      gl.attachShader(program, shader);
      gl.deleteShader(shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(program));
    gl.useProgram(program);
    const uniform = (name) => gl.getUniformLocation(program, name);
    const t = uniform('time'),
      progress = uniform('travel'),
      bank = uniform('roll'),
      size = uniform('scale'),
      finish = uniform('frost');
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.REPEAT);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, bitmap);
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.uniform1i(uniform('sky'), 0);
    gl.uniform1f(uniform('aspect'), bitmap.width / bitmap.height);
    canvas.dataset.engine = 'optical';
    return (time, { x, y, roll }, tint) => {
      gl.viewport(0, 0, canvas.width, canvas.height);
      gl.uniform2f(progress, x, y);
      gl.uniform1f(bank, roll);
      gl.uniform1f(t, time);
      gl.uniform1f(size, Math.max(245, Math.min(410, canvas.width * 0.5)));
      gl.uniform1f(finish, tint);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    };
  }

  // On browsers without WebGL2, paint through concentric aperture clips.
  // Reuse the same offscreen surface and the same seeded field on every frame.
  function software(canvas, bitmap) {
    const c = canvas.getContext('2d', { alpha: false });
    if (!c) return;
    const view = document.createElement('canvas');
    const sky = view.getContext('2d', { alpha: false });
    const stars = [];
    let seed = 93891;
    function next() {
      seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
      return seed / 4294967296;
    }
    for (let j = 0; j < 550; j++) stars.push({ x: next(), y: next(), z: 0.42 + 0.58 * next(), l: next() ** 4 });
    canvas.dataset.engine = 'aperture';
    return (time, { x, y, roll }, tint) => {
      const n = canvas.width,
        r = n / 2;
      if (view.width !== n || view.height !== n) view.width = view.height = n;
      const h = n * 1.25,
        w = (h * bitmap.width) / bitmap.height;
      const along = (x * 3 * h) % w;
      sky.save();
      sky.translate(r, r);
      sky.rotate(-roll);
      for (let k = -1; k <= 1; k++) {
        const left = k * w - along;
        if (left < n && left + w > -n) sky.drawImage(bitmap, left, -h * y, w, h);
      }
      sky.fillStyle = '#ebf6ff';
      const mod = (s) => ((s % 1) + 1) % 1;
      for (const star of stars) {
        const sx = (mod(star.x - ((x - 0.163) * 3.54) / star.z) - 0.5) * n * 1.5;
        const sy = (mod(star.y - ((y - 0.514) * 0.78) / star.z) - 0.5) * n * 1.5;
        sky.globalAlpha = star.l * 0.84;
        const d = Math.min(2.6, 0.65 + star.l * 1.55);
        sky.fillRect(sx, sy, d, d);
      }
      sky.restore();
      c.drawImage(view, 0, 0);
      for (let j = 16; j >= 0; j--) {
        const t = j / 16;
        const radius = (0.755 + 0.245 * t) * r;
        const k = 1 + (0.122 + 0.023 * Math.sin(time * 0.44 + roll)) * t * t + 0.092 * t * t * t * t;
        c.save();
        c.beginPath();
        c.arc(r, r, radius, 0, Math.PI * 2);
        if (j > 0) c.arc(r, r, radius - r * 0.0159, 0, Math.PI * 2, true);
        c.clip('evenodd');
        c.drawImage(view, r - r * k, r - r * k, n * k, n * k);
        c.restore();
      }
      const shine = c.createRadialGradient(r, r, 0.68 * r, r, r, r);
      shine.addColorStop(0, 'rgba(180,215,252,' + 0.017 * tint + ')');
      shine.addColorStop(0.74, 'rgba(106,160,211,.045)');
      shine.addColorStop(0.96, 'rgba(161,211,225,.20)');
      shine.addColorStop(1, 'rgba(229,247,255,.57)');
      c.fillStyle = shine;
      c.fillRect(0, 0, n, n);
      c.save();
      c.strokeStyle = '#d6eef351';
      c.lineWidth = 1.4;
      c.beginPath();
      c.arc(r, r, 0.97 * r, 3.7 + roll, 4.57 + roll);
      c.stroke();
      c.restore();
    };
  }
  function playing() {
    return !paused && !motion.matches && !reducedData;
  }
  function readable() {
    return (
      host?.isConnected && document.documentElement.dataset.window !== 'coast' && visible && !document.hidden
    );
  }
  function syncLabel() {
    if (!host) return;
    const fixed = motion.matches || reducedData;
    host.disabled = fixed;
    const label = fixed
      ? 'View of the galaxy. Motion disabled.'
      : paused
        ? 'Resume the view through the window'
        : 'Pause the view through the window';
    host.setAttribute('aria-label', label);
    host.title = label;
    host.dataset.moving = String(playing());
  }
  function frame(now) {
    raf = 0;
    if (!readable() || !paint) return;
    const running = playing();
    const dt = previous ? Math.min(0.125, (now - previous) * 0.001) : 0;
    const fps = canvas.dataset.engine === 'optical' ? 30 : 20;
    if (previous && running && dt < 1 / fps - 0.001) {
      raf = requestAnimationFrame(frame);
      return;
    }
    if (running) {
      const requested = document.body.classList.contains('offline') ? 0.24 : Number(host.dataset.pace || '.55');
      const target = Number.isFinite(requested) ? Math.max(0.24, Math.min(3.35, requested)) : 0.55;
      // Integrate velocity, never multiply absolute time by a new speed.
      pace += (target - pace) * (1 - Math.exp(-dt / 1.35));
      elapsed += dt * pace;
    }
    previous = now;
    paint(elapsed, cameraAt(elapsed), document.documentElement.dataset.finish === 'sea' ? 1 : 0.24);
    if (running) raf = requestAnimationFrame(frame);
  }
  function invalidate() {
    if (raf) cancelAnimationFrame(raf);
    previous = 0;
    raf = 0;
    if (!host) return;
    syncLabel();
    if (readable() && paint) frame(performance.now());
  }
  function resize() {
    if (!host || !canvas) return;
    const w = host.querySelector('.pane').clientWidth;
    if (w < 2) return;
    const max = canvas.dataset.engine === 'optical' ? 1152 : 750;
    const extent = Math.max(2, Math.min(max, Math.ceil(w * Math.min(devicePixelRatio || 1, 2))));
    if (extent !== canvas.width) canvas.width = canvas.height = extent;
    invalidate();
  }
  function mountSky(forceSoftware = false) {
    if (!host || !image?.width) return;
    const make = () => {
      const el = document.createElement('canvas');
      el.setAttribute('aria-hidden', 'true');
      return el;
    };
    canvas = make();
    paint = null;
    if (!forceSoftware) {
      try {
        paint = glass(canvas, image);
      } catch (e) {
        console.warn('Using the software lens.', e.message);
      }
    }
    if (!paint) {
      canvas = make();
      paint = software(canvas, image);
    }
    if (!paint) return;
    canvas.addEventListener(
      'webglcontextlost',
      (e) => {
        e.preventDefault();
        if (e.target === canvas) mountSky(true);
      },
      { once: true },
    );
    host.querySelector('.pane').replaceChildren(canvas);
    resize();
  }
  function reconnect() {
    const next = at('[data-observatory]');
    if (host === next) return;
    observer?.disconnect();
    area?.disconnect();
    if (raf) cancelAnimationFrame(raf);
    raf = 0;
    host = next;
    if (!host) return;
    visible = true;
    if (!image) {
      image = panorama();
      image.then((result) => {
        image = result;
        mountSky();
      });
    } else if (canvas) {
      host.querySelector('.pane').replaceChildren(canvas);
    } else if (image.width) mountSky();
    host.onclick = () => {
      if (motion.matches || reducedData) return;
      paused = !paused;
      try {
        localStorage.setItem('agency.sky.paused', paused ? 'yes' : 'no');
      } catch {}
      invalidate();
    };
    area = new IntersectionObserver(([entry]) => {
      visible = entry.isIntersecting;
      invalidate();
    });
    area.observe(host);
    observer = new ResizeObserver(resize);
    observer.observe(host);
    invalidate();
  }
  const sceneObserver = new MutationObserver(reconnect);
  sceneObserver.observe(document.getElementById('app') || document.body, { subtree: true, childList: true });
  new MutationObserver(invalidate).observe(document.documentElement, {
    attributes: true,
    attributeFilter: ['data-window', 'data-finish'],
  });
  motion.addEventListener('change', invalidate);
  document.addEventListener('visibilitychange', invalidate);
  reconnect();
})();

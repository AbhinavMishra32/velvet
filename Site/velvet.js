// Velvet's site: the icon's glass opens into a film, a lens walks through it, and a Mac opens. No libraries.
{
const $ = s => document.querySelector(s), all = s => [...document.querySelectorAll(s)];
const calm = matchMedia('(prefers-reduced-motion: reduce)').matches;
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), part = (x, a, b) => clamp((x - a) / (b - a)), ease = x => x * x * (3 - 2 * x), mix = (a, b, t) => a + (b - a) * t;
const reach = .62;   // the opening ends with the lens inside its film
const through = el => { const r = el.getBoundingClientRect(); return clamp(-r.top / (r.height - innerHeight)); };

// ---- the lens
const code = `#version 300 es
precision highp float;
uniform vec2 size, middle; uniform bool whole; uniform float scale, film, near, deep, change, glow, dim, ratioA, ratioB; uniform sampler2D A, B, dA, dB; out vec4 o;
float bow(float x) { return .372 + .215 * x * x; }
float raw(vec2 p) { return pow(pow(abs(p.x) / .735, 15.) + pow(abs(p.y) / bow(p.x), 13.), 1. / 14.) - 1.; }
float shape(vec2 p) { vec2 e = vec2(.002, 0); vec2 g = vec2(raw(p + e.xy) - raw(p - e.xy), raw(p + e.yx) - raw(p - e.yx)) / .004; return raw(p) / max(length(g), .9); }
vec2 fit(vec2 uv, float r) { float s = size.x / size.y; vec2 k = s > r ? vec2(1., r / s) : vec2(s / r, 1.); vec2 c = vec2(s < r ? .60 : .5, .5); c = clamp(c, k * .5, 1. - k * .5); return (uv - .5) * k + c; }
// every place throws a disc as large as it is out of focus; bright places keep their strength
vec3 lens(sampler2D T, sampler2D D, vec2 uv, float r, float focus, float all) {
  int many = 40; float d = texture(D, uv).r, wide = textureLod(D, uv, 4.).r;
  float own = abs(d - focus) * .021 + all, R = max(own, (wide > d ? abs(wide - focus) * .015 : 0.) + all);
  many = R < .006 ? 16 : R < .02 ? 28 : 40; if (R < .0007) return pow(textureLod(T, uv, 0.).rgb, vec3(2.2));
  float turn = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233))) * 43758.5453) * .5, lod = max(0., log2(R * 1600. * 1.9 / sqrt(float(many)) / 1.6)); vec3 c = vec3(0); float n = 0.;
  for (int i = 0; i < many; i++) { float q = sqrt((float(i) + .5) / float(many)), a = float(i) * 2.39996 + turn; vec2 u = uv + vec2(cos(a), sin(a) * r) * q * R;
    float e = texture(D, u).r, reach = abs(e - focus) * .021 + all, w = smoothstep(q * R * .6, q * R * 1.05 + .0004, reach) * (e < d - .12 ? min(1., own / R + .05) : 1.) + .002;
    vec3 s = pow(textureLod(T, u, lod).rgb, vec3(2.2)); float b = dot(s, vec3(.3, .6, .1)); w *= 1. + 9. * b * b * smoothstep(.002, .015, R); c += s * w; n += w; }
  return c / n; }
vec3 pool(vec3 c, vec2 p, vec2 at, vec2 s, vec3 k, float w) { vec2 q = (p - at) / s; return mix(c, pow(k, vec3(2.2)), w * exp(-dot(q, q))); }
void main() {
  if (whole) { vec2 uv = gl_FragCoord.xy / size; vec3 c = change < 1. ? lens(A, dA, fit(uv, ratioA), ratioA, near, deep) : vec3(0); if (change > 0.) c = mix(c, lens(B, dB, fit(uv, ratioB), ratioB, near, deep), change); o = vec4(pow(max(c * dim, 0.), vec3(1. / 2.2)) + (fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(.06711056, .00583715)))) - .5) / 255., 1); return; }   // inside the film, the glass costs nothing any more
  vec2 px = gl_FragCoord.xy, p = (px - middle) / scale; float d = shape(p), t = max(0., -d), line = 1.5 / scale; vec2 e = vec2(.004, 0), g = vec2(shape(p + e.xy) - shape(p - e.xy), shape(p + e.yx) - shape(p - e.yx)); g /= max(length(g), 1e-4);
  float rest = 1. - film, bend = .05 * pow(1. - clamp(t / .07, 0., 1.), 2.) * smoothstep(3000., 600., scale); vec2 uv = (px - g * bend * scale) / size;
  vec3 c = vec3(0);
  if (film > 0.) { if (change < 1.) c = lens(A, dA, fit(uv, ratioA), ratioA, near, deep); if (change > 0.) c = mix(c, lens(B, dB, fit(uv, ratioB), ratioB, near, deep), change); }
  if (rest > 0.) { float v = clamp(p.y / bow(p.x), -1., 1.); vec3 s = pow(vec3(.915, .915, .93) * (.95 + .05 * v), vec3(2.2));
    s = pool(s, p, vec2(-.80, -.20), vec2(.34, .46), vec3(.43, .24, .96), .95); s = pool(s, p, vec2(-.28, -.52), vec2(.40, .36), vec3(.95, .20, .50), .92); s = pool(s, p, vec2(.26, -.50), vec2(.38, .34), vec3(1., .62, .24), .95); s = pool(s, p, vec2(.82, -.18), vec2(.30, .48), vec3(.22, .42, 1.), .92); c = mix(c, s, rest); }
  float edge = smoothstep(4000., 900., scale); c += vec3(1.) * exp(-pow((t - line * 1.2) / (line * 1.6), 2.)) * (.12 + .75 * max(0., g.y) + .30 * max(0., -g.y)) * edge; c += c * exp(-t / .03) * .25 * edge;
  float inside = smoothstep(line, -line, d); vec3 out_ = vec3(0);
  if (inside < 1.) { float a = length(max(abs(p) - vec2(.66, .36), 0.)), l = smoothstep(-.9, .1, p.x), m = smoothstep(-.1, .9, p.x); vec3 h = mix(mix(vec3(.20, .08, .75), vec3(.62, .07, .30), l), vec3(.10, .16, .80), m * m); h = mix(h, vec3(.75, .26, .10), .55 * exp(-pow((p.x - .26) / .30, 2.))); out_ = h * (exp(-a / .11) * .10 + exp(-a / .30) * .035) * mix(.35, 1., smoothstep(.45, -.55, p.y)) * glow; }
  c = mix(out_, c, inside) * dim; o = vec4(pow(max(c, 0.), vec3(1. / 2.2)) + (fract(52.9829189 * fract(dot(px, vec2(.06711056, .00583715)))) - .5) / 255., 1); }`;

const stage = $('#stage'), canvas = $('#lens'), hero = $('#hero'), shade = $('.shade'), hint = $('#hint'), says = all('.say'); let draw = null, ready = false, picked = null, maps = [];
const picture = src => new Promise((ok, no) => { const i = new Image(); i.onload = () => ok(i); i.onerror = no; i.src = src; });
async function begin() {
  const gl = canvas.getContext('webgl2', { antialias: false, alpha: false, powerPreference: 'high-performance' }); if (!gl) throw 'no webgl2';
  const make = (k, s) => { const x = gl.createShader(k); gl.shaderSource(x, s); gl.compileShader(x); if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) throw gl.getShaderInfoLog(x); return x; };
  const pr = gl.createProgram(); gl.attachShader(pr, make(gl.VERTEX_SHADER, `#version 300 es
void main() { vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2); gl_Position = vec4(p * 2. - 1., 0, 1); }`)); gl.attachShader(pr, make(gl.FRAGMENT_SHADER, code)); gl.linkProgram(pr); if (!gl.getProgramParameter(pr, gl.LINK_STATUS)) throw gl.getProgramInfoLog(pr); gl.useProgram(pr);
  const at = {}; for (const n of ['size', 'middle', 'whole', 'scale', 'film', 'near', 'deep', 'change', 'glow', 'dim', 'ratioA', 'ratioB', 'A', 'B', 'dA', 'dB']) at[n] = gl.getUniformLocation(pr, n);
  gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
  const load = (i, n) => { gl.activeTexture(gl.TEXTURE0 + n); gl.bindTexture(gl.TEXTURE_2D, gl.createTexture()); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB8, gl.RGB, gl.UNSIGNED_BYTE, i); gl.generateMipmap(gl.TEXTURE_2D); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR); for (const w of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, w, gl.MIRRORED_REPEAT); };
  let W = 0, H = 0, was = 0, slow = 0, quality = 1, best = 34;
  draw = s => { const t = performance.now(), gap = t - was; was = t; if (gap < 250) { best = Math.min(best + .02, Math.max(gap, 7)); slow = clamp(slow + (gap > Math.max(21, best * 1.7) ? 1 : -.25), 0, 8); if (slow >= 8 && quality > .3) { quality *= .7; slow = 0; } }   // a device that can't keep up gets a coarser picture, never a slower one
    const w = innerWidth, h = canvas.clientHeight, k = Math.min(devicePixelRatio || 1, 2, Math.sqrt(1.7e6 * quality / (w * h))), cw = Math.round(w * k), ch = Math.round(h * k); if (cw !== W || ch !== H) { canvas.width = W = cw; canvas.height = H = ch; gl.viewport(0, 0, W, H); }
    gl.uniform2f(at.size, W, H); gl.uniform2f(at.middle, W * .5, H * (1 - s.y)); gl.uniform1i(at.whole, s.whole ? 1 : 0); gl.uniform1f(at.scale, s.scale * k); for (const n of ['film', 'near', 'deep', 'change', 'glow', 'dim']) gl.uniform1f(at[n], s[n]); gl.drawArrays(gl.TRIANGLES, 0, 3); };
  for (const [n, u] of [['A', 0], ['B', 1], ['dA', 2], ['dB', 3]]) gl.uniform1i(at[n], u);
  for (let n = 0; n < 4; n++) { const d = document.createElement('canvas'); d.width = d.height = 1; load(d, n); }   // the glass stands there at once, before any film has loaded
  gl.uniform1f(at.ratioA, 16 / 9); gl.uniform1f(at.ratioB, 16 / 9); wake();
  const l = await Promise.all(['img/sintel.jpg', 'img/sintel-depth.jpg'].map(picture)); l.forEach((i, n) => load(i, n * 2)); gl.uniform1f(at.ratioA, l[0].width / l[0].height);
  maps = l.map((i, n) => { if (n < 1) return { ratio: i.width / i.height }; const c = document.createElement('canvas'); c.width = i.width; c.height = i.height; const x = c.getContext('2d', { willReadFrequently: true }); x.drawImage(i, 0, 0); return { at: (u, v) => x.getImageData(clamp(Math.floor(u * c.width), 0, c.width - 1), clamp(Math.floor(v * c.height), 0, c.height - 1), 1, 1).data[0] / 255 }; });
  ready = true; now.film = -1; wake();
  canvas.addEventListener('webglcontextlost', () => document.documentElement.classList.add('flat'));
}

// where everything stands at one moment of the scroll
const now = { p: 0, near: 1, film: -1 }; let last = '', span = 16;
function scene() {
  const p = now.p, w = innerWidth, h = canvas.clientHeight || innerHeight, first = Math.min(w * (w < 600 ? .42 : .52), h * .335, 400) / .735, full = Math.max(w / 2 / .72, h / 2 / .366) * 1.06, open = ease(part(p, .02, .22));
  const s = { scale: first * Math.pow(full / first, open), y: mix(w < 600 ? .33 : .32, .5, ease(part(p, .02, .16))), film: ready ? ease(part(p, .03, .13)) : 0, glow: 1 - part(p, .1, .2), change: ease(part(p, .69, .75)), dim: 1 - ease(part(p, .585, .62)) * .94 };
  s.whole = open >= 1 && s.film >= 1; let near = p < .3 ? 1 : p < .62 ? mix(1, .47, ease(part(p, .36, .46))) : 0; if (p >= .5 && p < .64) near = mix(.47, .03, ease(part(p, .53, .61))); if (p >= .64) near = mix(.03, .62, ease(part(p, .7, .82)));
  s.deep = (1 - ease(part(p, .06, .25))) * .012 + ease(part(p, .62, .70)) * (1 - ease(part(p, .74, .83))) * .062; s.want = picked ?? near; return s;
}
function lay() {
  const p = now.p; const s = scene(); now.near += (s.want - now.near) * (calm ? 1 : 1 - Math.exp(-span / 140)); s.near = now.near; const k = [s.scale, s.y, s.film, s.near.toFixed(4), s.deep, s.change, s.dim, innerWidth, innerHeight].join();
  if (draw && k !== last && stage.getBoundingClientRect().bottom > -50) { last = k; draw(s); }
  const away = part(p, .015, .075); hero.style.opacity = 1 - away; hero.style.transform = `translateY(${-away * 40}px)`; hero.style.visibility = away === 1 ? 'hidden' : '';
  let dark = 0; for (const e of says) { const a = +e.dataset.from, b = +e.dataset.to, v = Math.min(part(p, a, a + .03), 1 - part(p, b - .03, b)); e.style.opacity = v; e.style.transform = `translateY(${(1 - part(p, a, a + .05)) * 34 - part(p, b - .04, b) * 24}px)`; dark = Math.max(dark, v); } shade.style.opacity = dark;
  hint.style.opacity = ready && draw && p > .29 && p < .56 && picked === null ? 1 : 0;
  return Math.abs(s.want - now.near) > .0008;
}

// tapping: focus goes to whatever is there
stage.addEventListener('click', e => { if (!ready || now.p < .24 || now.p > .585 || e.target.closest('a')) return; const m = maps[1], r = maps[0].ratio, w = canvas.clientWidth, h = canvas.clientHeight, s = w / h, kx = s > r ? 1 : s / r, ky = s > r ? r / s : 1, c = clamp(s < r ? .6 : .5, kx / 2, 1 - kx / 2);
  picked = m.at((e.clientX / w - .5) * kx + c, (e.clientY / h - .5) * ky + .5); held = scrollY; wake(); });
let held = 0;

// ---- the Mac
const mac = $('#mac'), lid = $('#lid'), book = $('#book'), shots = all('.screen img'), notes = all('#notes p'), floor = $('.floor'), hue = ['196 104 52', '150 170 110', '110 110 130']; let step = -1;
function machine() {
  const r = mac.getBoundingClientRect(); if (r.top > innerHeight || r.bottom < 0) return; const p = through(mac), up = calm ? 1 : ease(part(innerHeight - r.top, innerHeight * .55, innerHeight * 1.75));
  lid.style.transform = `rotateX(${(-90 * (1 - up)).toFixed(2)}deg)`; lid.style.filter = up < 1 ? `brightness(${(.25 + .75 * up).toFixed(2)})` : ''; book.style.transform = `scale(${(.86 + .14 * up).toFixed(4)})`; floor.style.opacity = up;
  const x = part(p, .22, .95) * 3; shots.forEach((e, i) => { const inn = i ? part(x, i - .14, i + .14) : 1, next = i < 2 ? part(x, i + .86, i + 1.14) : 0, soft = calm ? 0 : Math.max(i ? Math.sin(Math.PI * inn) : 0, Math.sin(Math.PI * next)) * 22; if (i) e.style.opacity = ease(part(inn, .3, .7)); e.style.filter = soft > .3 ? `blur(${soft.toFixed(1)}px)` : ''; }); notes.forEach((e, i) => { const v = Math.min(i ? part(x, i + .02, i + .18) : part(p, .1, .2), i < 2 ? 1 - part(x, i + .82, i + .98) : 1); e.style.opacity = v; e.style.transform = `translateY(${(1 - v) * 14}px)`; });
  const n = clamp(Math.floor(x), 0, 2); if (n !== step) { step = n; floor.style.background = `radial-gradient(50% 100% at 50% 0, rgb(${hue[n]} / .3), transparent)`; }
}
const shiftOver = () => $('#shift').getBoundingClientRect().bottom < innerHeight * .2, hands = $('#hands'), one = $('.one'), bar = $('#bar');
function rest() { bar.classList.toggle('on', now.p >= reach && shiftOver()); if (calm) return; const r = hands.getBoundingClientRect(); if (r.top < innerHeight && r.bottom > 0) one.style.transform = `translateY(${(clamp((r.top + r.height / 2 - innerHeight / 2) / innerHeight, -1, 1) * 70).toFixed(1)}px)`; }

let going = false, before = 0; function wake() { if (!going) { going = true; before = performance.now() - 16; requestAnimationFrame(tick); } }
function tick(t) { span = clamp(t - before, 1, 400); before = t; const to = through(stage) * reach; now.p += (to - now.p) * (calm ? 1 : 1 - Math.exp(-span / 95)); const still = Math.abs(to - now.p) < .00005; if (still) now.p = to; const more = lay(); machine(); rest(); if (!still || more) requestAnimationFrame(tick); else going = false; }
addEventListener('scroll', () => { if (picked !== null && Math.abs(scrollY - held) > 60) picked = null; wake(); }, { passive: true }); addEventListener('resize', () => { last = ''; wake(); });
now.p = through(stage) * reach; begin().catch(e => { console.warn('The lens needs WebGL 2:', e); document.documentElement.classList.add('flat'); draw = null; wake(); }); wake();
}

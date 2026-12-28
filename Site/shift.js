// The transition, taken apart: the player lifts off the film, the film comes apart by depth, a sheet of light reads it from front to back,
// blur builds up from the back, and the next scene is read and comes into focus the same way. Everything is drawn live from two stills and their depth maps.
{
const $ = s => document.querySelector(s), all = s => [...document.querySelectorAll(s)], calm = matchMedia('(prefers-reduced-motion: reduce)').matches;
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), part = (x, a, b) => clamp((x - a) / (b - a)), ease = x => x * x * (3 - 2 * x), slow = x => x * x * x * (x * (x * 6 - 15) + 10), mix = (a, b, t) => a + (b - a) * t;
const root = $('#shift'), canvas = $('#depths'), ui = $('#player'), says = all('#shift .tell'), knob = $('#knob'), done = $('#done'), peek = $('#peek'), clock = $('#clock'), left = $('#left'), shade = $('#shift .shade'), above = $('#shift .above');
const N = 4, FROM = +root.dataset.start, TO = +root.dataset.end, LONG = +root.dataset.long;   // layers of film, and the seconds the jump goes between

const quad = `#version 300 es
uniform mat4 m; uniform vec2 half_; out vec2 uv; void main() { vec2 q = vec2(gl_VertexID & 1, gl_VertexID >> 1); uv = q; gl_Position = m * vec4((q * 2. - 1.) * half_, 0, 1); }`;
// Finer depth: every point asks its neighbours of the same colour how far away they are, so the edges of the map follow the edges of the picture.
const refine = `#version 300 es
precision highp float; in vec2 uv; uniform sampler2D T, D; out vec4 o;
void main() { vec3 c = texture(T, uv).rgb; vec2 px = 1. / vec2(textureSize(D, 0)); float s = 0., n = 0.;
  for (int y = -4; y <= 4; y++) for (int x = -4; x <= 4; x++) { vec2 u = uv + vec2(x, y) * px * .6; vec3 k = textureLod(T, u, 1.).rgb - c; float w = exp(-dot(k, k) * 34. - float(x * x + y * y) * .09); s += texture(D, u).r * w; n += w; } o = vec4(vec3(s / n), 1); }`;
// An edge belongs to one side or the other: distances in between are only the map's own softness.
const snap = `#version 300 es
precision highp float; in vec2 uv; uniform sampler2D T, D; out vec4 o;
void main() { float d = texture(D, uv).r, a = d, b = d; for (int i = 0; i < 24; i++) { float t = float(i) * .2618, k = i % 2 == 0 ? .0050 : .0026; float e = texture(D, uv + vec2(cos(t), sin(t) * 2.4) * k).r; a = min(a, e); b = max(b, e); }
  float w = b - a, t = (d - a) / max(w, 1e-3); o = vec4(vec3(mix(d, mix(a, b, smoothstep(.42, .58, t)), smoothstep(.07, .14, w))), 1); }`;
// One layer: everything at least this near. What a nearer layer hides is left open here and filled from around it in the next step.
const cut = `#version 300 es
precision highp float; in vec2 uv; uniform sampler2D T, D; uniform float low, high; out vec4 o;
float over(sampler2D D, vec2 uv, float low) { float s = step(low, texture(D, uv).r) * 2., n = 2.; for (int i = 0; i < 16; i++) { float t = float(i) * 2.39996, k = .0004 + .0019 * sqrt(float(i) / 16.); s += step(low, texture(D, uv + vec2(cos(t), sin(t) * 2.4) * k).r); n++; } return smoothstep(.30, .70, s / n); }   // a cut with a smooth line
void main() { float d = texture(D, uv).r, a = over(D, uv, low) * (1. - over(D, uv, high)); if (low <= 0.) { for (int i = 0; i < 12; i++) { float t = float(i) * .5236; d = max(d, texture(D, uv + vec2(cos(t), sin(t) * 2.4) * .006).r); } a = 1. - smoothstep(high - .07, high - .01, d); } o = vec4(texture(T, uv).rgb * a, a); }`;
const fill = `#version 300 es
precision highp float; in vec2 uv; uniform sampler2D T, D; uniform float low; out vec4 o;
float over(sampler2D D, vec2 uv, float low) { float s = step(low, texture(D, uv).r) * 2., n = 2.; for (int i = 0; i < 16; i++) { float t = float(i) * 2.39996, k = .0004 + .0019 * sqrt(float(i) / 16.); s += step(low, texture(D, uv + vec2(cos(t), sin(t) * 2.4) * k).r); n++; } return smoothstep(.30, .70, s / n); }   // a cut with a smooth line
void main() { vec3 c = vec3(0); float full = 0.; for (float l = 0.; l < 10.; l++) { vec4 s = textureLod(T, uv, l); float k = smoothstep(l < 1. ? .5 : .004, l < 1. ? .95 : .30, s.a) * (1. - full); c += s.rgb / max(s.a, .003) * k; full += k; } c /= max(full, 1e-3);
  float d = texture(D, uv).r, own = max(textureLod(T, uv, 0.).a, smoothstep(.12, .6, textureLod(T, uv, 2.).a)), round_ = smoothstep(.34, .46, textureLod(T, uv, 7.).a), a = low <= 0. ? 1. : over(D, uv, low) * max(own * smoothstep(.10, .26, textureLod(T, uv, 3.).a), round_); o = vec4(c * a, a); }`;
const show = `#version 300 es
precision highp float; in vec2 uv; out vec4 o;
uniform sampler2D T, D; uniform float R, ratio, low, high, light, before, after, seen, dim, alone, rim; uniform vec2 crop; uniform float cx;
vec3 lin(vec3 c) { return c * c; }
vec3 ramp(float d) { vec3 c = mix(vec3(.045, .03, .20), vec3(.30, .15, .92), smoothstep(0., .38, d)); c = mix(c, vec3(.98, .22, .48), smoothstep(.34, .66, d)); return mix(c, vec3(1., .80, .52), smoothstep(.64, 1., d)); }
void main() {
  vec4 c = vec4(0);
  if (R < .0006) { c = texture(T, uv); c.rgb = lin(c.rgb / max(c.a, 1e-3)) * c.a; }
  else { if (textureLod(T, uv, 7.).a < .003) discard; int many = R < .008 ? 12 : R < .02 ? 20 : 26; float n = 0., turn = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(.06711056, .00583715)))) * 6.2832, lod = max(0., log2(R * 1600. * 2. / sqrt(float(many))));
    for (int i = 0; i < many; i++) { float q = sqrt((float(i) + .5) / float(many)), a = float(i) * 2.39996 + turn; vec4 s = textureLod(T, uv + vec2(cos(a), sin(a) * ratio) * q * R, lod); vec3 l = lin(s.rgb / max(s.a, 1e-3)); float b = dot(l, vec3(.3, .6, .1)), w = 1. + 26. * b * b * smoothstep(.003, .02, R); c += vec4(l * s.a, s.a) * w; n += w; } c /= n; }
  vec2 e = abs(uv - vec2(cx, .5)) / crop; float edge = max(e.x, e.y); if (edge > .5) discard;   // the same piece of the film that fills the window
  float raw = texture(D, uv).r, d = clamp(raw, low, high), step_ = fwidth(raw);
  // behind the sheet of light the picture has become its own depth map
  float read = light > 5. ? 0. : smoothstep(-.012, .012, (d - light) * 1.), map = max(read * before, (1. - read) * after) * seen;
  float lines = smoothstep(1.4, .0, abs(fract(d * 22.) - .5) / max(fwidth(d * 22.), .02)) * .34; vec3 hue = lin(ramp(d)), k = hue * (.55 + .9 * sqrt(dot(c.rgb, vec3(.3, .6, .1)) / max(c.a, 1e-3))) + (hue + .04) * lines * 1.6;
  c.rgb = mix(c.rgb, k * c.a, map);
  float gap = d - light, beam = exp(-gap * gap / .00012); c.rgb += (vec3(1., .84, .95) * beam * (.22 + 1.5 * smoothstep(0., .003, step_)) + vec3(.55, .16, .60) * exp(-abs(gap) / .035) * .28) * seen * c.a;
  vec2 side = (.5 - e) / fwidth(e); float line = 1. - smoothstep(.6, 2., min(side.x, side.y)); c = mix(c, vec4(.75, .72, .95, 1.), line * rim * .55);
  o = vec4(min(sqrt(max(c.rgb / max(c.a, 1e-3) * dim, 0.)), vec3(1.)) * c.a, c.a) * alone; }`;
// the sheet itself: a pane of light with a hard lower edge, the way a scanner's line looks from the side
const pane = `#version 300 es
precision highp float; in vec2 uv; out vec4 o; uniform float seen, time; uniform vec2 crop;
void main() { vec2 e = abs(uv - .5) * 2., side = (1. - e) / fwidth(e); float b = min(side.x, side.y), line = exp(-b * b / 3.), halo = exp(-b / 16.); vec2 g = abs(fract(uv * vec2(32., 20.) + .5) - .5) / fwidth(uv * vec2(32., 20.)); float grid = (1. - smoothstep(0., 1.2, min(g.x, g.y))) * .10, wave = .5 + .5 * sin(uv.y * 9. - time * 2.);
  vec3 c = mix(vec3(.55, .35, 1.), vec3(1., .40, .62), uv.x); o = vec4((c * (halo * .55 + grid * (.5 + wave) + .035) + vec3(1., .92, .98) * line) * seen, 0.); }`;

let gl = null, P = {}, film = [], ready = false, W = 0, H = 0, quality = 1, late = 0, was = 0, easy = 0, drops = 0, best = 34;
const picture = src => new Promise((ok, no) => { const i = new Image(); i.onload = () => ok(i); i.onerror = no; i.src = src; });
function program(f) { const p = gl.createProgram(); for (const [k, s] of [[gl.VERTEX_SHADER, quad], [gl.FRAGMENT_SHADER, f]]) { const x = gl.createShader(k); gl.shaderSource(x, s); gl.compileShader(x); if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) throw gl.getShaderInfoLog(x); gl.attachShader(p, x); } gl.linkProgram(p); if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw gl.getProgramInfoLog(p); const u = {}; for (let i = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i--;) { const n = gl.getActiveUniform(p, i).name; u[n] = gl.getUniformLocation(p, n); } return { p, u }; }
function texture(i, w, h, fine) { const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t); if (i) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, i); else gl.texStorage2D(gl.TEXTURE_2D, Math.floor(Math.log2(Math.max(w, h))) + 1, fine ? gl.RGBA16F : gl.RGBA8, w, h); if (i) gl.generateMipmap(gl.TEXTURE_2D); gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR); for (const k of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, k, gl.MIRRORED_REPEAT); return t; }
const flat = new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
function bake(p, T, D, w, h, more = {}, fine = false) { const t = texture(null, w, h, fine), f = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, f); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0); gl.viewport(0, 0, w, h); gl.disable(gl.BLEND); gl.useProgram(p.p); gl.uniformMatrix4fv(p.u.m, false, flat); gl.uniform2f(p.u.half_, 1, 1); gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, D); gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_2D, T); if (p.u.T) gl.uniform1i(p.u.T, 0); if (p.u.D) gl.uniform1i(p.u.D, 1); for (const n in more) gl.uniform1f(p.u[n], more[n]); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); gl.bindFramebuffer(gl.FRAMEBUFFER, null); gl.deleteFramebuffer(f); gl.bindTexture(gl.TEXTURE_2D, t); gl.generateMipmap(gl.TEXTURE_2D); return t; }

async function begin() {
  gl = canvas.getContext('webgl2', { antialias: true, alpha: true, premultipliedAlpha: true, powerPreference: 'high-performance' }); if (!gl) throw 'no webgl2';
  const l = await Promise.all(['img/scene-a.jpg', 'img/scene-a-depth.jpg', 'img/scene-b.jpg', 'img/scene-b-depth.jpg'].map(picture)), r = program(refine), c = program(cut), f = program(fill); n_ = program(snap); float = !!gl.getExtension('EXT_color_buffer_float'); P = { show: program(show), pane: program(pane) }; gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
  for (const [n, cuts, face] of [[0, root.dataset.cutsA, root.dataset.faceA], [2, root.dataset.cutsB, root.dataset.faceB]]) { const w = l[n].width, h = l[n].height, T = texture(l[n]), D = bake(n_, T, bake(r, T, texture(l[n + 1]), w, h), w, h), e = [0, ...cuts.split(' ').map(Number), 1.2], layers = []; for (let i = 0; i < N && e[i] < 1; i++) { const open = bake(c, T, D, w, h, { low: e[i], high: e[i + 1] }, float), t = bake(f, open, D, w, h, { low: e[i] }); gl.deleteTexture(open); layers.push({ t, low: e[i], high: e[i + 1], mid: (Math.max(e[i], 0) + Math.min(e[i + 1], 1)) / 2 }); } film.push({ T, D, layers, ratio: w / h, face: Number(face), aim: Number(n ? root.dataset.aimB : root.dataset.aimA) }); }
  ready = true; root.classList.add('live'); wake(); canvas.addEventListener('webglcontextlost', e => { e.preventDefault(); root.classList.remove('live'); ready = false; film.length = 0; wake(); }, { once: true });
  canvas.addEventListener('webglcontextrestored', () => begin().catch(e => console.warn('The transition could not start again:', e)), { once: true });
}

// ---- one camera for the canvas and for the page's own player, in the page's units: x to the right, y down, z towards you
const times = (a, b) => { const o = new Float32Array(16); for (let c = 0; c < 4; c++) for (let r = 0; r < 4; r++) { let s = 0; for (let k = 0; k < 4; k++) s += a[k * 4 + r] * b[c * 4 + k]; o[c * 4 + r] = s; } return o; };
const move = (x, y, z) => new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, y, z, 1]), size = s => new Float32Array([s, 0, 0, 0, 0, s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1]);
const tip = a => { const c = Math.cos(a), s = Math.sin(a); return new Float32Array([1, 0, 0, 0, 0, c, s, 0, 0, -s, c, 0, 0, 0, 0, 1]); }, pan = a => { const c = Math.cos(a), s = Math.sin(a); return new Float32Array([c, 0, -s, 0, 0, 1, 0, 0, s, 0, c, 0, 0, 0, 0, 1]); };

let p = 0, last = '', going = false, before = 0, clockwork = 0;
const two = x => String(Math.floor(x)).padStart(2, '0'), say = t => t < 3600 ? `${Math.floor(t / 60)}:${two(t % 60)}` : `${Math.floor(t / 3600)}:${two(t / 60 % 60)}:${two(t % 60)}`;
function lay(now) {
  const box = canvas.getBoundingClientRect(), w = box.width, h = box.height, small = w < 700; if (box.bottom < 0 || box.top > innerHeight) return;
  // the journey
  const scrub = slow(part(p, .085, .175)), apart = slow(part(p, .18, .30)) * (1 - slow(part(p, .445, .515))), apart2 = slow(part(p, .635, .70)) * (1 - slow(part(p, .80, .88))), open = ready ? Math.max(apart, apart2 * .8) : 0, second = p > .625;
  const soft = slow(part(p, .47, .60)) * (1 - slow(part(p, .655, .72)) * .55), focus = slow(part(p, .775, .90)), swap = ease(part(p, .60, .65)), dimmed = slow(part(p, .955, 1));
  // the player
  const at = mix(FROM, TO, scrub), up = 1 - ease(part(p, .43, .50)) + ease(part(p, .90, .94)), x = `${(at / LONG * 100).toFixed(2)}%`; knob.style.left = x; done.style.width = x; peek.style.left = small ? `min(${x}, 100% - 20px)` : x; clock.textContent = say(at); left.textContent = '-' + say(LONG - at); peek.style.opacity = part(p, .078, .092) * (1 - part(p, .178, .20)); knob.style.scale = 1 + .35 * part(p, .07, .085) * (1 - part(p, .175, .19));
  // the camera
  const turn = small ? .5 : .62, orbit = apart2 > 0 ? -mix(turn * .75, turn * .45, part(p, .64, .86)) : mix(turn * .85, turn * 1.08, part(p, .2, .5)), far = (small ? 3.2 : 1.9) * w, s = mix(1, small ? .55 : .54, open), deep = Math.min(w, h * 1.6) * (small ? 1.15 : .80);
  const see = new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, -1 / far, 0, 0, 0, 1]), view = times(times(times(times(see, move(small ? 0 : -open * w * .012, -open * h * (small ? .155 : h > w ? .13 : .055), 0)), tip(-open * .20)), pan(open * orbit)), size(s)), place = z => times(view, move(0, 0, z * open * deep));
  const lift = place(.80); ui.style.transform = `matrix3d(${[...lift].map(v => +v.toFixed(6)).join()})`; ui.style.opacity = clamp(up) * (apart2 > 0 ? part(p, .90, .94) : 1); ui.style.visibility = clamp(up) < .01 ? 'hidden' : ''; ui.style.setProperty('--open', open.toFixed(3));
  let dark = 0; for (const e of says) { const a = +e.dataset.from, b = +e.dataset.to, v = Math.min(part(p, a, a + .022), 1 - part(p, b - .022, b)); e.style.opacity = v; e.style.visibility = v ? 'visible' : 'hidden'; e.style.transform = `translateY(${(1 - ease(part(p, a, a + .035))) * 26 - part(p, b - .03, b) * 18}px)`; dark = Math.max(dark, v); } shade.style.opacity = dark * (1 - open); above.style.opacity = 1 - open;
  if (!ready) return;
  const gap = now - was; was = now; if (gap < 250) { best = Math.min(best + .02, Math.max(gap, 7)); late = clamp(late + (gap > Math.max(21, best * 1.7) ? 1 : -.25), 0, 10); easy = gap < best * 1.25 ? easy + 1 : 0; if (late >= 10 && quality > .5) { quality *= .72; late = 0; drops++; } else if (easy > 120 && quality < 1 && drops < 3) { quality = Math.min(1, quality / .72); easy = 0; } }
  const k = Math.min(devicePixelRatio || 1, 2, Math.sqrt(2.1e6 * quality * (p > .585 && p < .69 ? .45 : 1) / (w * h))), cw = Math.round(w * k), ch = Math.round(h * k); if (cw !== W || ch !== H) { canvas.width = W = cw; canvas.height = H = ch; }
  gl.viewport(0, 0, W, H); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT); gl.enable(gl.BLEND);
  const lens = new Float32Array([2 / w, 0, 0, 0, 0, -2 / h, 0, 0, 0, 0, -1 / (far * 4), 0, 0, 0, 0, 1]);
  const paint = (F, alpha, light, seen, front, back, blurred, plain) => { const { p: pr, u } = P.show, tall = Math.max(h, w / F.ratio), wide = tall * F.ratio; gl.useProgram(pr); gl.uniform1i(u.T, 0); gl.uniform1i(u.D, 1); gl.activeTexture(gl.TEXTURE1); gl.bindTexture(gl.TEXTURE_2D, F.D); gl.activeTexture(gl.TEXTURE0);
    const room = w / wide / 2, cx = clamp(small ? F.aim : mix(.5, F.aim, .6), room, 1 - room), aside = move((.5 - cx) * wide, 0, 0); gl.uniform1f(u.cx, cx); gl.uniform2f(u.half_, wide / 2, -tall / 2); gl.uniform2f(u.crop, w / wide, h / tall); gl.uniform1f(u.ratio, F.ratio); gl.uniform1f(u.light, light); gl.uniform1f(u.seen, seen); gl.uniform1f(u.before, front); gl.uniform1f(u.after, back); gl.uniform1f(u.dim, 1 - dimmed * .92); gl.uniform1f(u.alone, alpha); gl.uniform1f(u.rim, open); gl.blendFuncSeparate(gl.ONE, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    const one = (y, i) => { gl.uniformMatrix4fv(u.m, false, times(lens, times(place(y.mid - .5), aside))); gl.bindTexture(gl.TEXTURE_2D, y.t); gl.uniform1f(u.low, i ? y.low : 0); gl.uniform1f(u.high, Math.min(1, y.high)); gl.uniform1f(u.R, y.plain ? 0 : blurred(y.mid)); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); }; if (plain < 1) F.layers.forEach(one);
    if (plain > 0) { gl.uniform1f(u.alone, alpha * plain); one({ t: F.T, low: 0, high: 1, mid: .5, plain: true }, 0); } };   // lying flat and in focus, it is the film's own picture, untouched
  const sheet = (light, seen) => { if (seen <= 0) return; const { p: pr, u } = P.pane, k = 1.06; gl.useProgram(pr); gl.uniformMatrix4fv(u.m, false, times(lens, place(light - .5))); gl.uniform2f(u.half_, w / 2 * k, -h / 2 * k); gl.uniform1f(u.seen, seen); gl.uniform1f(u.time, clockwork); gl.blendFunc(gl.ONE, gl.ONE); gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4); };
  // blur comes from the back: the farthest layer goes first, the nearest last
  const A = film[0], B = film[1], from = d => slow(clamp(soft * 1.9 - d * .9)) * .050, back = d => { const all_ = .050 * (1 - slow(part(p, .655, .74)) * .72), own = Math.abs(d - mix(0, B.face, focus)) * .030; return mix(all_, own * (1 - slow(part(p, .87, .945))), slow(part(p, .72, .86))); };
  const lightA = mix(1.12, -.12, part(p, .30, .43)), seenA = part(p, .29, .31) * (1 - part(p, .43, .45)), mapA = 1 - ease(part(p, .455, .52)), lightB = mix(-.12, 1.12, part(p, .69, .78)), seenB = part(p, .68, .695) * (1 - part(p, .78, .795)), mapB = ease(part(p, .66, .69));
  if (swap < 1) { const r = p > .29; paint(A, 1, r ? (p < .45 ? lightA : -.2) : 9, r ? 1 : 0, p < .45 ? 1 : mapA, 0, from, p < .3 ? 1 - part(open, 0, .05) : 0); }
  if (swap > 0) { const r = p > .655; paint(B, swap, r ? (p < .795 ? lightB : 1.2) : 9, r ? 1 : 0, mapB, 0, back, ease(part(p, .895, .94))); }
  if (seenA > 0) sheet(lightA, seenA); if (seenB > 0) sheet(lightB, seenB);
  return seenA + seenB > 0;
}
function wake() { if (!going) { going = true; before = performance.now() - 16; requestAnimationFrame(tick); } }
function tick(t) {
  const gap = clamp(t - before, 1, 400), r = root.getBoundingClientRect(), to = clamp(-r.top / (r.height - innerHeight)); before = t; clockwork += gap / 1000; p += (to - p) * (calm ? 1 : 1 - Math.exp(-gap / 105)); const still = Math.abs(to - p) < .00004; if (still) p = to;
  const k = [p, innerWidth, innerHeight, ready].join(), alive = k !== last || !still ? lay(t) : lay(t); last = k; if ((!still || alive && !calm) && r.top < innerHeight && r.bottom > 0) requestAnimationFrame(tick); else going = false;
}
addEventListener('scroll', wake, { passive: true }); addEventListener('resize', wake); { const r = root.getBoundingClientRect(); p = clamp(-r.top / (r.height - innerHeight)); } wake();
// nothing is loaded until the section comes near
new IntersectionObserver((e, o) => { if (e[0].isIntersecting) { o.disconnect(); begin().catch(x => console.warn('The transition needs WebGL 2:', x)); } }, { rootMargin: '250% 0px' }).observe(root);
}

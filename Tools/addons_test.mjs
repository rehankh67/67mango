// Runs every add-on that comes with the app, the way the app does, and checks what it draws.
//   node Tools/addons_test.mjs [--shots DIR]      DIR: a picture (SVG) of everything each add-on makes
import fs from 'node:fs'; import vm from 'node:vm'; import path from 'node:path'; import { fileURLToPath } from 'node:url';
const root = path.join(path.dirname(fileURLToPath(import.meta.url)), '..'), dir = path.join(root, 'SuperiorNotes/Addons');
const prelude = fs.readFileSync(path.join(dir, 'addon-prelude.js'), 'utf8');
const inkSrc = fs.readFileSync(path.join(root, 'SuperiorNotes/Services/InkFont.swift'), 'utf8');
export const glyphs = {}; for (const m of inkSrc.slice(0, inkSrc.indexOf('static func strokes')).matchAll(/"(\\?.)": "([^"]*)"/gu)) glyphs[m[1].replace('\\', '')] = m[2];
const lo = g => Math.min(...g.split(/[ |]/).map(p => +p.split(',')[0])), hi = g => Math.max(...g.split(/[ |]/).map(p => +p.split(',')[0]));
const widths = { ' ': 3.2 }; for (const c in glyphs) widths[c] = hi(glyphs[c]) - lo(glyphs[c]) + 1.5;
let bad = 0, ran = 0; export const fail = m => { bad++; console.log('FAIL ' + m); }; const ok = (c, m) => { ran++; if (!c) fail(m); };
const CELL = 18.82, grid = { gx: CELL, gy: CELL, ox: 0, oy: 0 };

function load(file) {
  const src = fs.readFileSync(path.join(dir, file), 'utf8'), man = JSON.parse(src.slice(src.indexOf('{'), src.indexOf('*/')));
  const ctx = vm.createContext({}); vm.runInContext(prelude + '\n' + src, ctx, { filename: file, timeout: 2000 });
  const store = {}, opts = {}; for (const o of man.options || []) opts[o.key] = o.value;
  const run = (fn, arg = {}, more = {}) => {
    ctx.__in = JSON.stringify({ fn, arg: { cell: CELL, grid, key: 'k', doc: 'd', page: { width: 800, height: 1035, number: 1 }, ink: '#1d1d1f', ...arg }, options: { ...opts, ...(more.options || {}) }, store, widths, ink: '#1d1d1f', text: more.text });
    const r = JSON.parse(vm.runInContext('__run(__in)', ctx, { timeout: 2000 }));
    for (const o of r.ops) if (o.op === 'store') o.value === undefined ? delete store[o.key] : store[o.key] = o.value;
    return r;
  };
  return { man, run, src, ctx };
}
function textInk(o) {                       // the same layout the app uses
  const out = []; let k = o.size / 6, w = 0, sc = 1, dy = 0, brace = false; const put = (c, s, d) => { const g = glyphs[c]; if (!g && c !== ' ') miss.add(c); if (g) for (const part of g.split('|')) out.push(part.split(' ').map(p => { const [x, y] = p.split(',').map(Number); return [w + (x - lo(g)) * k * s, (y - 3) * k * s + d]; })); w += (widths[c] ?? 3.2) * k * s; };
  const T = [...o.text.replace(/−/g, '-').replace(/µ/g, 'μ')];
  for (let i = 0; i < T.length; i++) { const c = T[i]; if ((c === '^' || c === '_') && i + 1 < T.length) { if (brace) { put(T[i + 1], 0.5, dy + (c === '^' ? -1.2 : 1.2) * k); i++; continue; } const s = 0.66, d = c === '^' ? -2.2 * k : 2.2 * k; if (T[i + 1] === '{') { brace = true; sc = s; dy = d; i++; } else { put(T[i + 1], s, d); i++; } continue; } if (c === '}' && brace) { brace = false; sc = 1; dy = 0; continue; } put(c, sc, dy); }
  const al = o.align === 'auto' ? (Math.abs(o.x) > Math.abs(o.y) * 1.2 ? (o.x > 0 ? 'left' : 'right') : 'center') : o.align;
  const ax = al === 'center' ? -w / 2 : al === 'right' ? -w : 0; return out.map(p => p.map(q => [q[0] + o.x + ax, q[1] + o.y]));
}
const miss = new Set();
function ink(r) { const out = []; for (const o of r.ops) { if (o.op === 'ink') out.push({ p: o.points, c: o.color, w: o.width || 2.2, f: o.fill, d: o.dash, t: o.tool }); if (o.op === 'text') for (const p of textInk(o)) out.push({ p, c: o.color, w: o.width || Math.max(1.1, o.size / 9) }); } return out; }
const box = S => { const b = [1e9, 1e9, -1e9, -1e9]; for (const s of S) for (const q of s.p) { b[0] = Math.min(b[0], q[0]); b[1] = Math.min(b[1], q[1]); b[2] = Math.max(b[2], q[0]); b[3] = Math.max(b[3], q[1]); } return b; };
function svg(S) { return S.map(s => `<path d="M${s.p.map(q => q[0].toFixed(1) + ' ' + q[1].toFixed(1)).join('L')}" fill="${s.f || 'none'}" stroke="${s.c || '#1d1d1f'}" stroke-width="${s.w}" ${s.t === 'hl' ? 'stroke-opacity=".4"' : ''} ${s.d ? `stroke-dasharray="${s.d === 'dot' ? '0 5' : '8 6'}"` : ''} stroke-linecap="round" stroke-linejoin="round"/>`).join(''); }
const shots = process.argv.includes('--shots') ? process.argv[process.argv.indexOf('--shots') + 1] : null, only = process.argv.includes('--only') ? process.argv[process.argv.indexOf('--only') + 1] : null;

// every button of every add-on, and every choice in its forms
for (const file of fs.readdirSync(dir).filter(f => f.startsWith('addon-') && f !== 'addon-prelude.js')) {
  if (only && !file.includes(only)) continue;
  const a = load(file), cells = [];
  for (const b of a.man.buttons || []) {
    const base = Object.fromEntries((b.fields || []).map(f => [f.key, f.value ?? ''])); let sets = [[b.name, base]];
    for (const f of (b.fields || []).filter(f => f.kind === 'choice')) for (const c of f.choices) if (c !== base[f.key]) sets.push([b.name + ' · ' + c, { ...base, ...(f.when || {}), [f.key]: c }]);
    for (const [name, arg] of sets) {
      const r = a.run(b.function, arg, { text: 'Page\n  90,120,300,140: Problem 3\nLowest used y: 300' }), S = ink(r), B = box(S);
      ok(!r.error, `${file} ${name}: ${r.error}`);
      ok(S.length || r.ops.some(o => o.op === 'say'), `${file} ${name}: draws nothing`);
      ok(S.every(s => s.p.length && s.p.every(q => q.every(Number.isFinite))), `${file} ${name}: a point isn't a number`);
      if (S.length) { const w = B[2] - B[0]; ok(w < 1200, `${file} ${name}: ${w | 0} wide`); cells.push([name, S, B]); }
      if (b.symbol === 'auto') { const i = a.run(b.function, { ...arg, icon: true }); ok(!i.error && ink(i).length, `${file} ${name}: no icon`); }
    }
  }
  for (const o of a.man.buttons || []) ok(typeof a.ctx[o.function] === 'function' || vm.runInContext('typeof ' + o.function, a.ctx) === 'function', `${file}: no ${o.function}`);
  if (shots) {
    let x = 20, y = 30, row = 0, out = ''; const W = 1500;
    for (const [n, S, B] of cells) { const k = Math.min(1, 700 / (B[2] - B[0])), w = Math.max(150, (B[2] - B[0]) * k + 30), h = (B[3] - B[1]) * k + 46; if (x + w > W) { x = 20; y += row; row = 0; } out += `<text x="${x}" y="${y}" font-size="12" font-family="Arial" fill="#0b6bcb">${n.replace(/&/g, '&amp;')}</text><g transform="translate(${x + 6 - B[0] * k} ${y + 12 - B[1] * k}) scale(${k})">${svg(S)}</g>`; x += w; row = Math.max(row, h); }
    fs.mkdirSync(shots, { recursive: true }); fs.writeFileSync(path.join(shots, file.replace('.js', '.svg')), `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${y + row + 20}"><rect width="100%" height="100%" fill="#fff"/>${out}</svg>`);
  }
}
ok(!miss.size, 'letters the ink font doesn\'t have: ' + [...miss].join(' '));
export { load, ink, box, ok, CELL, grid };

// ---------- answers, checked against known results ----------
const near = (a, b, t = 1e-6) => Math.abs(a - b) <= t * Math.max(1, Math.abs(b));
const has = (r, t) => r.ops.some(o => o.op === 'text' && o.text.includes(t));
if (!only) {
  const c = load('addon-circuits2.js'), J = e => vm.runInContext(e, c.ctx);
  for (const [t, v] of [['4.7k', 4700], ['10u', 1e-5], ['10 uF', 1e-5], ['2.2e3', 2200], ['1/4', 0.25], ['-3', -3], ['3 m', 3], ['5 mA', 0.005], ['4.7m', 0.0047], ['1,200', 1200], ['.5', 0.5], ['1M', 1e6]]) ok(near(J(`num(${JSON.stringify(t)})`), v), `num ${t} = ${J(`num(${JSON.stringify(t)})`)}`);
  ok(J('eng(4700,"Ω")') === '4.7 kΩ' && J('eng(0.0123456,"A")') === '12.3 mA' && J('eng(999.9,"V")') === '1 kV', 'eng');
  for (const [e, v] of [['2x^2-3x+1', 3], ['-x^2', -4], ['sin(pi x/4)', 1], ['2sin^2(x)', 2 * Math.sin(2) ** 2], ['e^(-x)', Math.exp(-2)], ['x y', 6], ['(x+1)(y-1)', 6], ['1/2x', 1], ['sqrt(x+2)/2', 1], ['2^3^0', 2], ['ln(e^x)', 2], ['x-y-1', -2]]) ok(near(J(`calc(${JSON.stringify(e)})({x:2,y:3})`), v), `calc ${e} = ${J(`calc(${JSON.stringify(e)})({x:2,y:3})`)}`);
  for (const e of ['2+', '(x', 'x)', '2 $ 3', '']) { let t = false; try { J(`calc(${JSON.stringify(e)})`); } catch { t = true; } ok(t, `calc should refuse ${e}`); }
  const cir = (k, more) => c.run('circuit', { kind: k, v: '12', a: '1k', b: '2.2k', c: '', work: '1', ...more });
  ok(has(cir('Voltage divider'), '8.25 V'), 'divider'); ok(has(cir('Current divider', { v: '10m' }), 'I_1 = I_s · R_2 / (R_1 + R_2) = 6.88 mA'), 'current divider');
  ok(has(cir('RC charging', { b: '10u' }), '10 ms'), 'RC'); ok(has(cir('Inverting op-amp', { v: '1', b: '10k' }), '-10 V'), 'op-amp'); ok(has(cir('Series RLC', { a: '100', b: '10m', c: '1u' }), '0.5, underdamped'), 'RLC');
  // drawn parts: the new version reads exactly what the first one read, and lays them the same
  const src = fs.readFileSync(path.join(root, 'SuperiorNotes/Services/BuiltinAddons.swift'), 'utf8'), L0 = src.slice(src.indexOf('// Circuits — electrical')), leg = vm.createContext({});
  vm.runInContext('var app={option:k=>k==="width"?2.2:k==="sensitivity"?0.5:null,storage:()=>0,call:()=>({text:""}),say(){}};' + L0.slice(0, L0.indexOf('"""#')), leg);
  const rnd = (s => () => (s = (s * 16807) % 2147483647) / 2147483647)(7), jig = P => P.map(q => [q[0] + (rnd() - 0.5) * 1.6, q[1] + (rnd() - 0.5) * 1.6]);
  const dense = P => P.flatMap((q, i) => i ? Array.from({ length: 6 }, (_, j) => [P[i - 1][0] + (q[0] - P[i - 1][0]) * (j + 1) / 6, P[i - 1][1] + (q[1] - P[i - 1][1]) * (j + 1) / 6]) : [q]);
  const turn = (P, a) => P.map(q => [300 + q[0] * Math.cos(a) - q[1] * Math.sin(a), 400 + q[0] * Math.sin(a) + q[1] * Math.cos(a)]);
  const zz = (n, h) => [[0, 0], [20, 0], ...Array.from({ length: n }, (_, k) => [24 + k * 9, k % 2 ? h : -h]), [28 + n * 9, 0], [48 + n * 9, 0]];
  const loops = n => Array.from({ length: n * 24 + 1 }, (_, i) => { const t = i / 24; return [t * 12 + 9 * Math.sin(t * 2 * Math.PI), -9 + 9 * Math.cos(t * 2 * Math.PI)]; });
  let same = 0, res = 0, indu = 0;
  for (let i = 0; i < 400; i++) {
    const P = jig(turn(i % 2 ? dense(zz(5 + i % 4, 7 + i % 6)) : loops(3 + i % 4), (i % 8) * Math.PI / 4 + (rnd() - 0.5) * 0.2)), e = { points: P, recent: [], lock: true, grid, cell: CELL, key: 'x' };
    const o = JSON.parse(vm.runInContext(`JSON.stringify(onHold(${JSON.stringify(e)})||null)`, leg)), n = c.run('onHold', e), np = n.ops.find(q => q.op === 'ink');
    if (o) { if (o.label === 'Resistor') res++; else indu++; }
    if ((o && n.ret && o.label === n.ret.label && JSON.stringify(o.replace[0].points) === JSON.stringify(np.points)) || (!o && !(n.ret && /Res|Ind/.test(n.ret.label)))) same++;
  }
  ok(same === 400 && res > 150 && indu >= 100, `drawn parts: ${same} of 400 the same as before (${res} resistors, ${indu} inductors)`);
  const hold = (pts, more) => c.run('onHold', { points: dense(pts), recent: [], lock: true, grid, cell: CELL, ends: [], ...more }), C = CELL;
  let w = hold([[10 * C + 3, 5 * C - 4], [16 * C - 5, 5 * C + 4]], { ends: [[10 * C, 5 * C], [16 * C, 5 * C]] }); ok(w.ret?.label === 'Wire' && JSON.stringify(w.ops[0].points) === JSON.stringify([[10 * C, 5 * C], [16 * C, 5 * C]]), 'wire joins both ends');
  w = hold([[10 * C, 5 * C + 2], [15 * C, 5 * C - 3], [15 * C + 3, 9 * C]], { ends: [[10 * C, 5 * C]] }); ok(w.ret?.label === 'Wire' && w.ops[0].points.length === 3, 'an L-shaped wire');
  ok(!hold([[100, 100], [300, 104]]).ret, 'a line away from any part is left alone'); ok(!hold([[10 * C, 5 * C], [15 * C, 10 * C]], { ends: [[10 * C, 5 * C]] }).ret, 'a slanted line is left alone');
}
const extra = path.join(root, 'Tools/addons_answers.mjs'); if (!only && fs.existsSync(extra)) (await import(extra)).default({ load, has, ok, near, vm, ink, box });
console.log(bad ? `${bad} of ${ran} add-on checks failed` : `${ran} add-on checks passed`); process.exit(bad ? 1 : 0);

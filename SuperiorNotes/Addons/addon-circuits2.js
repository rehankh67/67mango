/*addon
{"id":"circuits2","name":"Circuits","symbol":"draw:circuit","version":1,
"about":"Draw a part and hold the pen still: zigzag for a resistor, loops for an inductor, two short lines for a capacitor or battery, three for a ground. Wires join the parts they meet. Or place parts and whole circuits with their values.",
"can":["strokes"],
"options":[
 {"key":"sensitivity","name":"Recognition sensitivity","min":0,"max":1,"value":0.5},
 {"key":"width","name":"Line width","min":1,"max":5,"value":2.2},
 {"key":"labels","name":"Number the parts you draw","kind":"switch","value":0},
 {"key":"wires","name":"Join wires to parts","kind":"switch","value":1}],
"buttons":[
 {"name":"Resistor","symbol":"draw:resistor","function":"resistor","place":true,"group":"Parts"},
 {"name":"Capacitor","symbol":"draw:capacitor","function":"capacitor","place":true,"group":"Parts"},
 {"name":"Inductor","symbol":"draw:inductor","function":"inductor","place":true,"group":"Parts"},
 {"name":"Ground","symbol":"draw:ground","function":"ground","place":true,"group":"Parts"},
 {"name":"Switch","symbol":"draw:switch","function":"sw","place":true,"group":"Parts"},
 {"name":"Potentiometer","symbol":"auto","function":"pot","place":true,"group":"Parts"},
 {"name":"Lamp","symbol":"auto","function":"lamp","place":true,"group":"Parts"},
 {"name":"Fuse","symbol":"auto","function":"fuse","place":true,"group":"Parts"},
 {"name":"Transformer","symbol":"auto","function":"transformer","place":true,"group":"Parts"},
 {"name":"Voltmeter","symbol":"auto","function":"voltmeter","place":true,"group":"Parts"},
 {"name":"Ammeter","symbol":"auto","function":"ammeter","place":true,"group":"Parts"},
 {"name":"Terminals","symbol":"auto","function":"terminals","place":true,"group":"Parts"},
 {"name":"Battery","symbol":"draw:battery","function":"battery","place":true,"group":"Sources"},
 {"name":"Voltage","symbol":"draw:source","function":"source","place":true,"group":"Sources"},
 {"name":"Current","symbol":"draw:isource","function":"isource","place":true,"group":"Sources"},
 {"name":"AC","symbol":"auto","function":"acsource","place":true,"group":"Sources"},
 {"name":"Dependent V","symbol":"auto","function":"depv","place":true,"group":"Sources"},
 {"name":"Dependent I","symbol":"auto","function":"depi","place":true,"group":"Sources"},
 {"name":"Supply rail","symbol":"draw:vcc","function":"vcc","place":true,"group":"Sources"},
 {"name":"Diode","symbol":"draw:diode","function":"diode","place":true,"group":"Semiconductors"},
 {"name":"LED","symbol":"draw:led","function":"led","place":true,"group":"Semiconductors"},
 {"name":"Zener","symbol":"auto","function":"zener","place":true,"group":"Semiconductors"},
 {"name":"NPN","symbol":"draw:npn","function":"npn","place":true,"group":"Semiconductors"},
 {"name":"PNP","symbol":"auto","function":"pnp","place":true,"group":"Semiconductors"},
 {"name":"N-MOSFET","symbol":"auto","function":"nmos","place":true,"group":"Semiconductors"},
 {"name":"Op-amp","symbol":"draw:opamp","function":"opamp","place":true,"group":"Semiconductors"},
 {"name":"Part with a value","symbol":"textformat.123","function":"valued","group":"Circuits","fields":[
   {"key":"part","name":"Part","kind":"choice","choices":["Resistor","Capacitor","Inductor","Battery","Voltage source","Current source","AC source"],"value":"Resistor"},
   {"key":"name","name":"Name","value":"","hint":"R1, or leave empty to number it"},
   {"key":"value","name":"Value","value":"4.7k","hint":"4.7k, 10u, 12"},
   {"key":"dir","name":"Direction","kind":"choice","choices":["Across","Down"],"value":"Across"}]},
 {"name":"Ready-made circuit","symbol":"auto","function":"circuit","group":"Circuits","fields":[
   {"key":"kind","name":"Circuit","kind":"choice","choices":["Voltage divider","Current divider","Series loop","RC charging","RL circuit","Series RLC","Wheatstone bridge","Thevenin source","Inverting op-amp","Non-inverting op-amp"],"value":"Voltage divider"},
   {"key":"v","name":"Source","value":"12","hint":"volts, or amps for a current divider"},
   {"key":"a","name":"R1","value":"1k"},
   {"key":"b","name":"R2, C or L","value":"2.2k"},
   {"key":"c","name":"Third part","value":"","hint":"R3, or the C in RLC"},
   {"key":"work","name":"Write out the answer","kind":"switch","value":"1"}]},
 {"name":"Start numbering at 1","symbol":"arrow.counterclockwise","function":"renumber","group":"Circuits"}],
"tools":[{"name":"place_part","about":"Place a clean circuit part with its middle at x,y, turned by rotate degrees. It is 6 grid squares long with a lead at each end.","params":{"part":"resistor, capacitor, inductor, battery, source, isource, acsource, depv, depi, ground, diode, led, zener, sw, opamp, npn, pnp, nmos, pot, lamp, fuse, transformer, voltmeter, ammeter, vcc","x":"x","y":"y","rotate":"Degrees"}}]}
*/
// Circuits, second version. Recognising a drawn resistor or inductor is the first version's own code, unchanged.
function sens() { var s = +app.option('sensitivity'); return isNaN(s) ? 0.5 : s; }
function lw() { var w = +app.option('width'); return isNaN(w) || w <= 0 ? 2.2 : w; }
var CELL = 18.82;
function cellOf(s) { return s && s.grid ? Math.min(s.grid.gx, s.grid.gy) : (s && s.cell) || CELL; }

// ---------- reading a stroke (from the first version) ----------
function frame(P) {
  var a = P[0], b = P[P.length - 1], dx = b[0] - a[0], dy = b[1] - a[1], L = Math.hypot(dx, dy) || 1;
  return { a: a, b: b, ux: dx / L, uy: dy / L, nx: -dy / L, ny: dx / L, L: L };
}
function length(P) { var s = 0; for (var i = 1; i < P.length; i++) s += Math.hypot(P[i][0] - P[i - 1][0], P[i][1] - P[i - 1][1]); return s; }
function analyze(P) {
  var f = frame(P), along = [], across = [], amp = 0, back = 0, i;
  for (i = 0; i < P.length; i++) {
    var vx = P[i][0] - f.a[0], vy = P[i][1] - f.a[1];
    along.push(vx * f.ux + vy * f.uy); across.push(vx * f.nx + vy * f.ny);
    amp = Math.max(amp, Math.abs(across[i]));
    if (i && along[i] < along[i - 1]) back += along[i - 1] - along[i];
  }
  var h = amp * 0.5, dir = 0, ext = across[0], exti = 0, rev = 0, peaks = [];
  for (i = 1; i < across.length; i++) {
    var v = across[i];
    if (dir === 0) { if (Math.abs(v - ext) > h) { dir = v > ext ? 1 : -1; ext = v; exti = i; } continue; }
    if ((v - ext) * dir > 0) { ext = v; exti = i; } else if (Math.abs(v - ext) > h) { rev++; peaks.push(exti); dir = -dir; ext = v; exti = i; }
  }
  // how sharp each turn is: a zigzag turns all at once at its corners, a wave turns gradually.
  // turning within a small window round each peak ÷ turning over the whole half-wave
  var seg = length(P) / (rev + 1), sharp = 0;
  function hd(i, j) { return Math.atan2(P[j][1] - P[i][1], P[j][0] - P[i][0]); }
  function turn(k, reach) {
    var a = k, b = k, d = 0;
    while (a > 0 && d < reach) { d += Math.hypot(P[a][0] - P[a - 1][0], P[a][1] - P[a - 1][1]); a--; }
    d = 0; while (b < P.length - 1 && d < reach) { d += Math.hypot(P[b + 1][0] - P[b][0], P[b + 1][1] - P[b][1]); b++; }
    if (a === k || b === k) return 0;
    var t = Math.abs(hd(k, b) - hd(a, k)); if (t > Math.PI) t = 2 * Math.PI - t;
    return t;
  }
  // tips (far from the wire) vs. cusps (back near the wire): a zigzag has sharp tips; arches have round tips and sharp cusps
  var outS = 0, outN = 0, inS = 0, inN = 0;
  peaks.forEach(function (k) {
    var small = turn(k, Math.max(2, seg * 0.18)), big = turn(k, seg * 0.4);
    if (big > 0.6 && small / big > 0.8) sharp++;
    var r = big > 0.05 ? Math.min(1.6, small / big) : 0;
    if (Math.abs(across[k]) >= amp * 0.5) { outS += r; outN++; } else { inS += r; inN++; }
  });
  // humps all on one side of the line (an inductor drawn as arches)
  var up = 0, dn = 0; for (i = 0; i < across.length; i++) { if (across[i] > amp * 0.25) up++; else if (across[i] < -amp * 0.25) dn++; }
  var oneSide = (up + dn) ? Math.max(up, dn) / (up + dn) : 0;
  // how tightly packed the bumps are along the wire: a resistor's teeth are close together, a wave's are spread out
  var spacing = peaks.length >= 2 ? Math.abs(along[peaks[peaks.length - 1]] - along[peaks[0]]) / (peaks.length - 1) : f.L;
  var bodyMid = peaks.length ? (along[peaks[0]] + along[peaks[peaks.length - 1]]) / 2 : f.L / 2;
  var body = peaks.length >= 2 ? Math.abs(along[peaks[peaks.length - 1]] - along[peaks[0]]) / f.L : 0;
  return { bodyMid: bodyMid, spacing: spacing, body: body, tips: outN ? outS / outN : 0, tipN: outN, cusps: inN ? inS / inN : 0, cuspN: inN, seg: seg, f: f, amp: amp, len: length(P), back: back, rev: rev, oneSide: oneSide, sharp: peaks.length ? sharp / peaks.length : 0 };
}
function straight(P) {
  var f = frame(P); if (f.L < 8) return null;
  var dev = 0; for (var i = 0; i < P.length; i++) dev = Math.max(dev, Math.abs((P[i][0] - f.a[0]) * f.nx + (P[i][1] - f.a[1]) * f.ny));
  return dev < Math.max(2.5, f.L * 0.05) && length(P) < f.L * 1.15 ? f : null;
}
function mid(f) { return [(f.a[0] + f.b[0]) / 2, (f.a[1] + f.b[1]) / 2]; }
function parallel(f, g) { return Math.abs(f.ux * g.ux + f.uy * g.uy) > 0.94; }
function line(c, ang, half) { return [[c[0] - Math.cos(ang) * half, c[1] - Math.sin(ang) * half], [c[0] + Math.cos(ang) * half, c[1] + Math.sin(ang) * half]]; }
function snapPt(p, s) {
  if (!s.grid) return p;
  var g = s.grid; return [g.ox + Math.round((p[0] - g.ox) / g.gx) * g.gx, g.oy + Math.round((p[1] - g.oy) / g.gy) * g.gy];
}
function lockAng(F, s) {
  var ang = Math.atan2(F.uy, F.ux);
  if (s.lock === false) return ang;
  var q = Math.PI / 2, a90 = Math.round(ang / q) * q;
  if (Math.abs(ang - a90) < 0.45) return a90;               // lock to horizontal / vertical
  var q4 = Math.PI / 4; return Math.round(ang / q4) * q4;   // otherwise 45°
}
function laid(kind, F, m, s) {
  var C = cellOf(s), ang = lockAng(F, s), ux = Math.cos(ang), uy = Math.sin(ang);
  var c = snapPt([F.a[0] + F.ux * m.bodyMid, F.a[1] + F.uy * m.bodyMid], s);
  var B = 2 * C, half = B / 2;
  function t(p) { return (p[0] - c[0]) * ux + (p[1] - c[1]) * uy; }
  var ta = t(F.a), tb = t(F.b);
  if (ta > tb) { var sw = ta; ta = tb; tb = sw; }
  function sn(v) { return s.grid ? Math.round(v / C) * C : v; }
  ta = Math.min(-half, sn(ta)); tb = Math.max(half, sn(tb));
  var body = kind === 'Resistor' ? zigBody(B, 0.4 * C) : coilBody(B, 4);
  var pts = [[ta, 0], [-half, 0]].concat(body).concat([[half, 0], [tb, 0]]);
  return pts.map(function (q) { return [c[0] + q[0] * ux - q[1] * uy, c[1] + q[0] * uy + q[1] * ux]; });
}
function zigBody(B, A) { var o = []; for (var k = 0; k < 6; k++) o.push([-B / 2 + B * (k + 0.5) / 6, (k % 2 ? 1 : -1) * A]); return o; }
function coilBody(B, n) {
  var r = B / n / 2, o = [];
  for (var k = 0; k < n; k++) { var cx = -B / 2 + r * (2 * k + 1); for (var j = 0; j <= 12; j++) { var th = Math.PI - Math.PI * j / 12; o.push([cx + r * Math.cos(th), -r * 1.15 * Math.sin(th)]); } }
  return o;
}

// ---------- hold at the end of a stroke ----------
function onHold(s) {
  if (!s.points || s.points.length < 2) return;
  var P = s.points, k = sens(), need = k >= 0.4 ? 3 : 4;
  var m = analyze(P), F = m.f;
  if (F.L >= 30 && m.amp >= 3.5 && m.amp <= F.L * 0.45 && m.rev >= need) {
    var tipCut = 0.7 + (0.5 - k) * 0.3, steep = m.amp / m.spacing, adj = (0.5 - k) * 0.4, kind = null;
    if (m.back > F.L * (0.1 + (0.5 - k) * 0.1)) kind = 'Inductor';       // little loops
    else if (m.oneSide > 0.8) {
      if (m.tipN >= 2 && (m.tips < tipCut || (m.cuspN && m.cusps > m.tips * 1.2))) kind = 'Inductor';   // round bumps
      else if (m.tipN >= 2 && m.tips >= tipCut && steep >= 0.75 + adj) kind = 'Resistor';
    } else if (m.back < F.L * 0.1 && m.tips >= tipCut && steep >= 0.5 + adj) kind = 'Resistor';
    if (!kind) return;
    var pts = laid(kind, F, m, s), ang = lockAng(F, s), C = cellOf(s);
    draw.path(joinEnds(pts, s, C), { width: lw() });
    drawnLabel(kind === 'Resistor' ? 'R' : 'L', bodyMid(pts, kind), ang, C, s);
    return { label: kind };
  }
  return plates(s, P) || wire(s, P);
}
// short lines drawn one after another → capacitor / battery / ground
function plates(s, P) {
  var rec = s.recent || [], C = cellOf(s), W = lw(), f = straight(P);
  if (!f || f.L > 3.2 * C) return null;
  var lines = [{ id: null, f: f }];
  for (var i = rec.length - 1; i >= 0 && lines.length < 3; i--) {
    var g = straight(rec[i].points);
    if (!g || g.L > 3.2 * C || !parallel(f, g)) break;
    var dm = Math.hypot(mid(f)[0] - mid(g)[0], mid(f)[1] - mid(g)[1]);
    if (dm > Math.max(f.L, g.L) * 0.9) break;
    lines.push({ id: rec[i].id, f: g });
  }
  if (lines.length < 2) return null;
  var ang = lockAng(lines[0].f, s), nx = -Math.sin(ang), ny = Math.cos(ang);
  if (lines.length === 3) {
    var ord = lines.slice().sort(function (a, b) { return b.f.L - a.f.L; });
    var c0 = snapPt(mid(ord[0].f), s), c2 = mid(ord[2].f);
    if ((c2[0] - c0[0]) * nx + (c2[1] - c0[1]) * ny < 0) { nx = -nx; ny = -ny; }
    [0, 1, 2].forEach(function (j) { draw.path(line([c0[0] + nx * 0.4 * C * j, c0[1] + ny * 0.4 * C * j], ang, C * (1 - 0.33 * j)), { width: W }); });
    return { remove: [lines[1].id, lines[2].id], label: 'Ground' };
  }
  var g2 = lines[1].f, m1 = mid(f), m2 = mid(g2), battery = Math.min(f.L, g2.L) / Math.max(f.L, g2.L) < 0.7;
  var cc = snapPt([(m1[0] + m2[0]) / 2, (m1[1] + m2[1]) / 2], s);
  var longer = f.L >= g2.L ? m1 : m2, sg = ((longer[0] - cc[0]) * nx + (longer[1] - cc[1]) * ny) >= 0 ? 1 : -1, sep = 0.25 * C;
  draw.path(line([cc[0] + nx * sep * sg, cc[1] + ny * sep * sg], ang, 0.95 * C), { width: W });
  draw.path(line([cc[0] - nx * sep * sg, cc[1] - ny * sep * sg], ang, battery ? 0.5 * C : 0.95 * C), { width: W });
  // leads, one square long, so a wire has something to meet
  draw.path([[cc[0] + nx * sep, cc[1] + ny * sep], [cc[0] + nx * C, cc[1] + ny * C]], { width: W });
  draw.path([[cc[0] - nx * sep, cc[1] - ny * sep], [cc[0] - nx * C, cc[1] - ny * C]], { width: W });
  drawnLabel(battery ? 'V' : 'C', cc, ang + Math.PI / 2, C, s, 1.5);
  return { remove: [lines[1].id], label: battery ? 'Battery' : 'Capacitor' };
}
// the nearest end of a part or wire within reach
function near(p, s, C) {
  var best = null, bd = 0.8 * C;
  (s.ends || []).forEach(function (e) { var d = Math.hypot(e[0] - p[0], e[1] - p[1]); if (d < bd) { bd = d; best = e; } });
  return best;
}
function joinEnds(pts, s, C) {
  if (app.option('wires') === 0) return pts;
  // a lead that stops just short of another part's end runs on to it, when it lies on the same line
  function fix(end, next) {
    var e = near(end, s, C); if (!e) return end;
    var dx = end[0] - next[0], dy = end[1] - next[1], L = Math.hypot(dx, dy) || 1, off = Math.abs((e[0] - next[0]) * dy / L - (e[1] - next[1]) * dx / L);
    return off < 1.5 ? e : end;
  }
  var q = pts.slice(); q[0] = fix(q[0], q[1]); q[q.length - 1] = fix(q[q.length - 1], q[q.length - 2]); return q;
}
// a line (or an L) that starts or ends at a part: straightened and joined exactly
function wire(s, P) {
  if (app.option('wires') === 0 || !(s.ends || []).length) return;
  var C = cellOf(s), a = P[0], b = P[P.length - 1], ea = near(a, s, C), eb = near(b, s, C);
  if (!ea && !eb) return;
  var A = ea || snapPt(a, s), B = eb || snapPt(b, s), dx = B[0] - A[0], dy = B[1] - A[1], f = frame(P);
  if (Math.hypot(dx, dy) < 0.8 * C) return;
  // how far the pen strays from the straight line, and from each of the two L shapes
  function dist(path) {
    var w = 0; P.forEach(function (p) { var d = 1e9; for (var i = 1; i < path.length; i++) d = Math.min(d, seg(p, path[i - 1], path[i])); w = Math.max(w, d); }); return w;
  }
  function seg(p, u, v) { var x = v[0] - u[0], y = v[1] - u[1], L = x * x + y * y, t = L ? Math.max(0, Math.min(1, ((p[0] - u[0]) * x + (p[1] - u[1]) * y) / L)) : 0; return Math.hypot(p[0] - u[0] - x * t, p[1] - u[1] - y * t); }
  var flat = Math.abs(dx) >= Math.abs(dy), W = { width: lw() };
  if (Math.min(Math.abs(dx), Math.abs(dy)) < 0.45 * C) {              // level or upright
    if (!straight(P) && dist([A, B]) > 0.5 * C) return;
    if (!eb) B = flat ? [B[0], A[1]] : [A[0], B[1]]; else if (!ea) A = flat ? [A[0], B[1]] : [B[0], A[1]];
    draw.path([A, B], W); return { label: 'Wire', quiet: true };
  }
  var p1 = [A, [B[0], A[1]], B], p2 = [A, [A[0], B[1]], B], d1 = dist(p1), d2 = dist(p2), best = d1 < d2 ? p1 : p2;
  if (Math.min(d1, d2) > 0.9 * C || f.L > length(P) * 0.97) return;   // a slanted line stays the app's own line
  draw.path(best, W); return { label: 'Wire', quiet: true };
}
function bodyMid(pts) { var a = pts[1], b = pts[pts.length - 2]; return [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2]; }

// ---------- names and numbers: each page counts from 1 ----------
function next(prefix, p) {
  var key = 'n:' + (p.key || ''), t = {}; try { t = JSON.parse(app.storage(key) || '{}'); } catch (e) { }
  t[prefix] = (t[prefix] || 0) + 1; app.storage(key, JSON.stringify(t)); return prefix + '_' + (t[prefix] > 9 ? '{' + t[prefix] + '}' : t[prefix]);
}
function renumber(p) { app.storage('n:' + (p.key || ''), null); app.say('This page starts again at 1'); }
function drawnLabel(prefix, c, ang, C, s, far) {
  if (!+app.option('labels')) return;
  var n = [Math.sin(ang), -Math.cos(ang)]; if (n[1] > 0.3 || (Math.abs(n[1]) <= 0.3 && n[0] < 0)) n = [-n[0], -n[1]];
  var d = (far || 1.05) * C; draw.text(c[0] + n[0] * d, c[1] + n[1] * d, next(prefix, s), { size: 0.7 * C, align: Math.abs(n[0]) > 0.7 ? 'left' : 'center' });
}

// ---------- parts: middle at 0,0, six squares long, in squares ----------
function pen(C) {
  var W = { width: lw() };
  return {
    C: C, W: W,
    line: function () { var q = []; for (var i = 0; i < arguments.length; i += 2) q.push([arguments[i] * C, arguments[i + 1] * C]); draw.path(q, W); },
    closed: function () { var q = []; for (var i = 0; i < arguments.length; i += 2) q.push([arguments[i] * C, arguments[i + 1] * C]); draw.closed(q, W); },
    circle: function (x, y, r) { draw.circle(x * C, y * C, r * C, W); },
    arc: function (x, y, r, a, b) { draw.arc(x * C, y * C, r * C, a, b, W); },
    arrow: function (a, b, c, d) { draw.arrow(a * C, b * C, c * C, d * C, { width: lw(), head: 0.4 * C }); },
    leads: function (h) { this.line(-3, 0, -h, 0); this.line(h, 0, 3, 0); },
    plus: function (x, y, r) { r = r || 0.22; this.line(x - r, y, x + r, y); this.line(x, y - r, x, y + r); },
    minus: function (x, y, r) { r = r || 0.22; this.line(x - r, y, x + r, y); },
    name: function (t, y) { if (t) draw.label(0, (y === undefined ? -1.15 : y) * C, t, { size: 0.7 * C }); }
  };
}
function part(p, prefix, f, y) { var k = pen(cellOf(p)); f(k); if (p.icon) return; k.name(p.label !== undefined ? p.label : prefix ? next(prefix, p) : '', y); }
function resistor(p) { part(p, 'R', function (k) { var C = k.C; draw.path([[-3 * C, 0], [-C, 0]].concat(zigBody(2 * C, 0.4 * C)).concat([[C, 0], [3 * C, 0]]), k.W); }); }
function inductor(p) { part(p, 'L', function (k) { var C = k.C; draw.path([[-3 * C, 0], [-C, 0]].concat(coilBody(2 * C, 4)).concat([[C, 0], [3 * C, 0]]), k.W); }); }
function capacitor(p) { part(p, 'C', function (k) { k.leads(0.25); k.line(-0.25, -0.95, -0.25, 0.95); k.line(0.25, -0.95, 0.25, 0.95); }, -1.6); }
function battery(p) { part(p, 'V', function (k) { k.leads(0.25); k.line(-0.25, -1, -0.25, 1); k.line(0.25, -0.5, 0.25, 0.5); k.plus(-0.85, -0.55); }, -1.65); }
function source(p) { part(p, 'V', function (k) { k.leads(1); k.circle(0, 0, 1); k.plus(-0.5, 0); k.line(0.5, -0.22, 0.5, 0.22); }, -1.65); }
function isource(p) { part(p, 'I', function (k) { k.leads(1); k.circle(0, 0, 1); k.arrow(-0.6, 0, 0.6, 0); }, -1.65); }
function acsource(p) { part(p, 'V', function (k) { k.leads(1); k.circle(0, 0, 1); var q = []; for (var i = 0; i <= 24; i++) q.push([(-0.6 + 1.2 * i / 24) * k.C, -0.32 * k.C * Math.sin(i / 24 * 2 * Math.PI)]); draw.path(q, k.W); }, -1.65); }
function depv(p) { part(p, 'V', function (k) { k.leads(1.1); k.closed(-1.1, 0, 0, -1, 1.1, 0, 0, 1); k.plus(-0.5, 0, 0.18); k.line(0.5, -0.18, 0.5, 0.18); }, -1.65); }
function depi(p) { part(p, 'I', function (k) { k.leads(1.1); k.closed(-1.1, 0, 0, -1, 1.1, 0, 0, 1); k.arrow(-0.6, 0, 0.6, 0); }, -1.65); }
function ground(p) { part(p, '', function (k) { k.line(0, -1, 0, 0); k.line(-1, 0, 1, 0); k.line(-0.65, 0.4, 0.65, 0.4); k.line(-0.3, 0.8, 0.3, 0.8); }); }
function vcc(p) { part(p, '', function (k) { k.line(0, 1, 0, 0); k.line(-0.8, 0, 0.8, 0); }); if (!p.icon) draw.label(0, -0.95 * cellOf(p), p.label || 'V_{CC}', { size: 0.7 * cellOf(p) }); }
function diodeBody(k) { k.leads(0.7); k.closed(-0.7, -0.75, -0.7, 0.75, 0.7, 0); }
function diode(p) { part(p, 'D', function (k) { diodeBody(k); k.line(0.7, -0.75, 0.7, 0.75); }, -1.4); }
function led(p) { part(p, 'D', function (k) { diodeBody(k); k.line(0.7, -0.75, 0.7, 0.75); k.arrow(0.1, -0.85, 0.65, -1.5); k.arrow(0.55, -0.75, 1.1, -1.4); }, 1.4); }
function zener(p) { part(p, 'D', function (k) { diodeBody(k); k.line(0.4, -0.95, 0.7, -0.75, 0.7, 0.75, 1, 0.95); }, -1.5); }
function sw(p) { part(p, 'S', function (k) { k.leads(1); k.circle(-0.88, 0, 0.12); k.circle(0.88, 0, 0.12); k.line(-0.78, -0.07, 0.75, -0.95); }, -1.5); }
function pot(p) { part(p, 'R', function (k) { var C = k.C; draw.path([[-3 * C, 0], [-C, 0]].concat(zigBody(2 * C, 0.4 * C)).concat([[C, 0], [3 * C, 0]]), k.W); k.arrow(0, 2, 0, 0.5); }); }
function lamp(p) { part(p, 'B', function (k) { k.leads(0.9); k.circle(0, 0, 0.9); k.line(-0.64, -0.64, 0.64, 0.64); k.line(-0.64, 0.64, 0.64, -0.64); }, -1.5); }
function fuse(p) { part(p, 'F', function (k) { k.line(-3, 0, 3, 0); k.closed(-1, -0.4, 1, -0.4, 1, 0.4, -1, 0.4); }); }
function meter(p, t) { part(p, '', function (k) { k.leads(0.9); k.circle(0, 0, 0.9); draw.text(0, 0, t, { size: 0.9 * k.C, align: 'center' }); }); }
function voltmeter(p) { meter(p, 'V'); }
function ammeter(p) { meter(p, 'A'); }
function terminals(p) { part(p, '', function (k) { k.circle(-1, 0, 0.14); k.circle(1, 0, 0.14); if (!p.icon) { draw.text(-k.C, -0.75 * k.C, '+', { size: 0.6 * k.C, align: 'center' }); draw.text(k.C, -0.75 * k.C, '-', { size: 0.6 * k.C, align: 'center' }); } }); }
function transformer(p) {
  part(p, 'T', function (k) {
    [-1, 1].forEach(function (s) {
      var q = [[s * 2 * k.C, -2 * k.C], [s * 0.7 * k.C, -2 * k.C]];
      for (var i = 0; i < 4; i++) q = q.concat(draw.arcPts(s * 0.7 * k.C, (-1.5 + i) * k.C, 0.45 * k.C, 0.5 * k.C, -90, -90 + (s < 0 ? 180 : -180)));
      q.push([s * 2 * k.C, 2 * k.C]); draw.path(q, k.W);
    });
    k.line(-0.1, -1.9, -0.1, 1.9); k.line(0.1, -1.9, 0.1, 1.9);
  }, -2.7);
}
function bjt(p, n) {
  part(p, 'Q', function (k) {
    k.line(-2, 0, -0.5, 0); k.line(-0.5, -0.9, -0.5, 0.9); k.line(-0.5, -0.4, 0.6, -1.1, 0.6, -2); k.line(-0.5, 0.4, 0.6, 1.1, 0.6, 2); k.circle(0.05, 0, 1.4);
    if (n) k.arrow(-0.5, 0.4, 0.45, 1.0); else k.arrow(0.6, -1.1, -0.35, -0.5);
  }, 0);
}
function npn(p) { side(p, 'Q', function (q) { bjt(q, true); }); }
function pnp(p) { side(p, 'Q', function (q) { bjt(q, false); }); }
// a tall part: its name goes to the right, not through the top lead
function side(p, prefix, f) { var q = Object.assign({}, p, { label: '' }); f(q); if (!p.icon) draw.label(2 * cellOf(p), 0, p.label || next(prefix, p), { size: 0.7 * cellOf(p) }); }
function nmos(p) { side(p, 'M', function (q) { part(q, '', function (k) { k.line(-2, 0.6, -0.6, 0.6); k.line(-0.6, -0.7, -0.6, 0.7); [-0.7, 0, 0.7].forEach(function (y) { k.line(-0.35, y - 0.25, -0.35, y + 0.25); }); k.line(-0.35, -0.7, 0.7, -0.7, 0.7, -2); k.line(-0.35, 0.7, 0.7, 0.7, 0.7, 2); k.line(0.7, 0.7, 0.7, 0, -0.35, 0); k.arrow(0.5, 0, -0.3, 0); }); }); }
function opampBody(k) { k.closed(-1.5, -2, -1.5, 2, 1.7, 0); k.line(-3, -1, -1.5, -1); k.line(-3, 1, -1.5, 1); k.line(1.7, 0, 3, 0); k.minus(-1.05, -1); k.plus(-1.05, 1); }
function opamp(p) { part(p, 'U', opampBody, -2.1); }

var PARTS = { 'Resistor': [resistor, 'R', 'Ω'], 'Capacitor': [capacitor, 'C', 'F'], 'Inductor': [inductor, 'L', 'H'], 'Battery': [battery, 'V', 'V'], 'Voltage source': [source, 'V', 'V'], 'Current source': [isource, 'I', 'A'], 'AC source': [acsource, 'V', 'V'] };
function unit(t, u) { var v = num(t); return isNaN(v) ? String(t) : eng(v, u); }
// a part laid from one point to another (in squares from the drawing's corner), with its name and value beside it
function lay(p, kind, x1, y1, x2, y2, name, value, flip) {
  var C = cellOf(p), L = Math.hypot(x2 - x1, y2 - y1), a = Math.atan2(y2 - y1, x2 - x1), c = [(x1 + x2) / 2 * C, (y1 + y2) / 2 * C], from = __ops.length;
  PARTS[kind][0](Object.assign({}, p, { label: '' }));
  var add = __ops.splice(from), co = Math.cos(a), si = Math.sin(a), ext = (L / 2 - 3) * C;
  add.forEach(function (o) { if (o.points) { o.points = o.points.map(function (q) { var x = Math.abs(Math.abs(q[0]) - 3 * C) < 0.01 ? q[0] + (q[0] > 0 ? ext : -ext) : q[0]; return [c[0] + x * co - q[1] * si, c[1] + x * si + q[1] * co]; }); __ops.push(o); } });
  var up = Math.abs(si) > 0.7, big = { Resistor: 0.4, Inductor: 0.35 }[kind] || 1, d = (big + 0.5) * C * (flip ? -1 : 1), z = 0.66 * C;
  if (up) { var al = flip ? 'right' : 'left'; if (name) draw.text(c[0] + d, c[1] - (value ? 0.52 * C : 0), name, { size: z, align: al }); if (value) draw.text(c[0] + d, c[1] + (name ? 0.52 * C : 0), value, { size: z, align: al }); }
  else draw.text(c[0], c[1] - (flip ? -1 : 1) * (big + 0.6) * C, (name || '') + (name && value ? ' = ' : '') + (value || ''), { size: z, align: 'center' });
}
function valued(p) {
  var k = PARTS[p.part] || PARTS.Resistor, nm = String(p.name || '').trim() || (p.preview ? k[1] + '_1' : next(k[1], p));
  nm = nm.replace(/^([A-Za-z])(\d+)$/, '$1_{$2}');
  if (p.dir === 'Down') lay(p, p.part, 0, 0, 0, 6, nm, unit(p.value, k[2])); else lay(p, p.part, 0, 0, 6, 0, nm, unit(p.value, k[2]));
}
function circuit(p) {
  var C = cellOf(p), W = { width: lw() }, kind = p.kind || 'Voltage divider', V = num(p.v), a = num(p.a), b = num(p.b), c = num(p.c), out = [];
  function w() { var q = []; for (var i = 0; i < arguments.length; i += 2) q.push([arguments[i] * C, arguments[i + 1] * C]); draw.path(q, W); }
  function node(x, y) { draw.dot(x * C, y * C, 0.17 * C); }
  function term(x, y) { draw.circle(x * C, y * C, 0.14 * C, W); }
  function t(x, y, s, al) { draw.text(x * C, y * C, s, { size: 0.7 * C, align: al || 'left' }); }
  var r = function (v, d) { return isNaN(v) ? d : v; }, O = 'Ω';
  if (kind === 'Voltage divider') {
    a = r(a, 1000); b = r(b, 2200); V = r(V, 12);
    lay(p, 'Voltage source', 0, 0, 0, 10, 'V_s', eng(V, 'V'), true); w(0, 0, 6, 0); w(0, 10, 8.86, 10);
    lay(p, 'Resistor', 6, 0, 6, 5, 'R_1', eng(a, O), true); lay(p, 'Resistor', 6, 5, 6, 10, 'R_2', eng(b, O), true);
    w(6, 5, 8.86, 5); node(6, 5); node(6, 10); term(9, 5); term(9, 10.0); t(9.5, 5.3, '+'); t(9.5, 9.6, '-'); t(9.5, 7.5, 'V_{out}');
    out = ['V_{out} = V_s · R_2 / (R_1 + R_2)', '= ' + eng(V, 'V') + ' · ' + eng(b, O) + ' / (' + eng(a, O) + ' + ' + eng(b, O) + ')', 'V_{out} = ' + eng(V * b / (a + b), 'V')];
  } else if (kind === 'Current divider') {
    a = r(a, 1000); b = r(b, 2200); V = r(V, 0.01);
    lay(p, 'Current source', 0, 8, 0, 0, 'I_s', eng(V, 'A'), true); w(0, 0, 10, 0); w(0, 8, 10, 8);
    lay(p, 'Resistor', 5, 0, 5, 8, 'R_1', eng(a, O)); lay(p, 'Resistor', 10, 0, 10, 8, 'R_2', eng(b, O)); node(5, 0); node(5, 8);
    draw.arrow(4.2 * C, 0.6 * C, 4.2 * C, 2 * C, { width: 1.8, head: 0.35 * C }); t(3.9, 1.4, 'I_1', 'right'); draw.arrow(9.2 * C, 0.6 * C, 9.2 * C, 2 * C, { width: 1.8, head: 0.35 * C }); t(8.9, 1.4, 'I_2', 'right');
    out = ['I_1 = I_s · R_2 / (R_1 + R_2) = ' + eng(V * b / (a + b), 'A'), 'I_2 = I_s · R_1 / (R_1 + R_2) = ' + eng(V * a / (a + b), 'A')];
  } else if (kind === 'Series loop') {
    a = r(a, 1000); b = r(b, 2200); V = r(V, 12); var R = a + b + (isNaN(c) ? 0 : c);
    lay(p, 'Voltage source', 0, 0, 0, 7, 'V_s', eng(V, 'V'), true); lay(p, 'Resistor', 0, 0, 10, 0, 'R_1', eng(a, O)); lay(p, 'Resistor', 10, 0, 10, 7, 'R_2', eng(b, O));
    if (isNaN(c)) w(0, 7, 10, 7); else lay(p, 'Resistor', 0, 7, 10, 7, 'R_3', eng(c, O), true);
    draw.turn(5 * C, 3.5 * C, 1.1 * C, 180, 280, { width: 1.8 }); t(5, 3.5, 'I', 'center');
    out = ['I = V_s / R_{total} = ' + eng(V, 'V') + ' / ' + eng(R, O) + ' = ' + eng(V / R, 'A')];
  } else if (kind === 'RC charging' || kind === 'RL circuit') {
    var rc = kind === 'RC charging'; a = r(a, 1000); b = num(p.b); if (isNaN(b) || b >= 1) b = rc ? 1e-5 : 0.01; V = r(V, 12); var tau = rc ? a * b : b / a;
    lay(p, 'Voltage source', 0, 0, 0, 7, 'V_s', eng(V, 'V'), true); w(0, 0, 1, 0);
    term(1.14, 0); term(3.3, 0); w(1.25, -0.08, 3.1, -0.9); t(2.2, -1.6, 't = 0', 'center'); lay(p, 'Resistor', 3.44, 0, 10, 0, 'R', eng(a, O));
    lay(p, rc ? 'Capacitor' : 'Inductor', 10, 0, 10, 7, rc ? 'C' : 'L', eng(b, rc ? 'F' : 'H')); w(0, 7, 10, 7);
    out = rc ? ['τ = R · C = ' + eng(tau, 's'), 'v_C(t) = V_s (1 - e^{-t/τ}) = ' + fmt(V) + ' (1 - e^{-t/τ}) V'] : ['τ = L / R = ' + eng(tau, 's'), 'i(t) = V_s/R (1 - e^{-t/τ}) = ' + eng(V / a, 'A') + ' (1 - e^{-t/τ})'];
  } else if (kind === 'Series RLC') {
    a = r(a, 100); b = isNaN(b) || b >= 1 ? 0.01 : b; c = isNaN(c) || c >= 1 ? 1e-6 : c; V = r(V, 10); var w0 = 1 / Math.sqrt(b * c), z = a / (2 * Math.sqrt(b / c));
    lay(p, 'AC source', 0, 0, 0, 7, 'V_s', eng(V, 'V'), true); lay(p, 'Resistor', 0, 0, 6, 0, 'R', eng(a, O)); lay(p, 'Inductor', 6, 0, 12, 0, 'L', eng(b, 'H')); lay(p, 'Capacitor', 12, 0, 12, 7, 'C', eng(c, 'F')); w(0, 7, 12, 7);
    out = ['ω_0 = 1 / √(L·C) = ' + fmt(w0) + ' rad/s', 'ζ = (R/2) √(C/L) = ' + fmt(z) + (Math.abs(z - 1) < 0.005 ? ', critically damped' : z < 1 ? ', underdamped' : ', overdamped')];
  } else if (kind === 'Wheatstone bridge') {
    a = r(a, 1000); b = r(b, 1000); c = r(c, 1000); V = r(V, 5);
    lay(p, 'Voltage source', -3, 1, -3, 13, 'V_s', eng(V, 'V'), true); w(-3, 1, -3, 0, 7, 0, 7, 1); w(-3, 13, -3, 14, 7, 14, 7, 13);
    bridge(7, 1, 12, 7, 'R_2', eng(b, O), 1); bridge(7, 1, 2, 7, 'R_1', eng(a, O), -1); bridge(2, 7, 7, 13, 'R_3', eng(c, O), -1); bridge(12, 7, 7, 13, 'R_x', '', 1);
    node(7, 1); node(7, 13); node(2, 7); node(12, 7); w(2, 7, 5.6, 7); w(8.4, 7, 12, 7); draw.circle(7 * C, 7 * C, 1.4 * C, W); t(7, 7, 'V_g', 'center');
    out = ['Balanced (V_g = 0): R_x = R_2 · R_3 / R_1 = ' + eng(b * c / a, O)];
  } else if (kind === 'Thevenin source') {
    a = r(a, 1000); V = r(V, 12); lay(p, 'Voltage source', 0, 0, 0, 6, 'V_{th}', eng(V, 'V'), true); lay(p, 'Resistor', 0, 0, 7, 0, 'R_{th}', eng(a, O)); w(7, 0, 7.86, 0); w(0, 6, 7.86, 6); term(8, 0); term(8, 6); t(8.5, 0, 'a'); t(8.5, 6, 'b');
    out = ['I_N = V_{th} / R_{th} = ' + eng(V / a, 'A')];
  } else {
    var inv = kind === 'Inverting op-amp'; a = r(a, 1000); b = r(b, 10000); V = r(V, 1);
    var ox = 9, oy = 5, k = pen(C), from = __ops.length; opampBody(k); __ops.slice(from).forEach(function (o) { if (o.points) o.points = o.points.map(function (q) { return [q[0] + ox * C, q[1] + oy * C]; }); });
    w(6, 4, 6, 1); lay(p, 'Resistor', 6, 1, 13, 1, 'R_f', eng(b, O)); w(13, 1, 13, 5); w(12, 5, 14.86, 5); node(13, 5); node(6, 4); term(15, 5); t(15.5, 5, 'V_{out}');
    if (inv) { lay(p, 'Resistor', 0.14, 4, 6, 4, 'R_{in}', eng(a, O)); term(0, 4); t(-0.5, 4, 'V_{in}', 'right'); w(6, 6, 6, 8); gnd(6, 8); }
    else { lay(p, 'Resistor', 0, 4, 6, 4, 'R_{in}', eng(a, O)); w(0, 4, 0, 5); gnd(0, 5); w(3.14, 6, 6, 6); term(3, 6); t(2.5, 6.9, 'V_{in}', 'center'); }
    var G = inv ? -b / a : 1 + b / a;
    out = [inv ? 'V_{out} = -(R_f / R_{in}) · V_{in}' : 'V_{out} = (1 + R_f / R_{in}) · V_{in}', 'V_{out} = ' + fmt(G) + ' · ' + eng(V, 'V') + ' = ' + eng(G * V, 'V')];
  }
  function gnd(x, y) { w(x - 0.9, y, x + 0.9, y); w(x - 0.6, y + 0.4, x + 0.6, y + 0.4); w(x - 0.3, y + 0.8, x + 0.3, y + 0.8); }
  function bridge(x1, y1, x2, y2, n, v, sd) {
    var L = Math.hypot(x2 - x1, y2 - y1), A = Math.atan2(y2 - y1, x2 - x1), q = [[0, 0], [L / 2 - 1, 0]].concat(zigBody(2, 0.4).map(function (z) { return [z[0] + L / 2, z[1]]; })).concat([[L / 2 + 1, 0], [L, 0]]);
    draw.path(q.map(function (z) { return [(x1 + z[0] * Math.cos(A) - z[1] * Math.sin(A)) * C, (y1 + z[0] * Math.sin(A) + z[1] * Math.cos(A)) * C]; }), W);
    t((x1 + x2) / 2 + sd * 0.9, (y1 + y2) / 2 + (y1 < 5 ? -0.5 : 0.5), n + (v ? ' ' + v : ''), sd > 0 ? 'left' : 'right');
  }
  if (+p.work && !p.icon) { var y = 0; __ops.forEach(function (o) { if (o.points) o.points.forEach(function (q) { y = Math.max(y, q[1]); }); }); out.forEach(function (l, i) { draw.text(0, y + 1.9 * C + i * 1.5 * C, l, { size: 0.75 * C }); }); }
}
function place_part(a) {
  var f = { resistor: resistor, capacitor: capacitor, inductor: inductor, battery: battery, source: source, voltage_source: source, isource: isource, current_source: isource, acsource: acsource, depv: depv, depi: depi, ground: ground, diode: diode, led: led, zener: zener, sw: sw, 'switch': sw, opamp: opamp, npn: npn, pnp: pnp, nmos: nmos, pot: pot, lamp: lamp, fuse: fuse, transformer: transformer, voltmeter: voltmeter, ammeter: ammeter, vcc: vcc }[String(a.part || '').toLowerCase()];
  if (!f) throw new Error('Unknown part “' + a.part + '”.');
  f(a); return 'Placed ' + a.part + '. It is 6 squares (' + Math.round(6 * cellOf(a)) + ' units) long, its middle at the spot you gave.';
}

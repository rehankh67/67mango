import Foundation

extension Addons {
    /// The first Circuits, word for word, for anyone who prefers it. The one in use is Addons/addon-circuits2.js,
    /// whose resistor and inductor recognition is this one's (Tools/addons_test.mjs checks that they agree).
    nonisolated static let legacyCircuits: Addon =
        Addon(id: "circuits", name: "Circuits Legacy", symbol: "draw:circuit",
              about: "Draw a part and hold the pen still at the end, like shapes: zigzag → resistor, loops or bumps → inductor, two short lines → capacitor or battery, three stacked lines → ground. Every part comes out the same size and line width, lined up with the grid. Buttons place labelled parts (R1, C1…).",
              script: #"""
// Circuits — electrical engineering drawing.
// "Circuit drawing" (the Circuits button) on:
//   zigzag → resistor · row of loops → inductor · two short parallel lines → capacitor
//   (one shorter → battery) · three stacked lines getting shorter → ground
//   a straight line → a clean wire, straightened to horizontal/vertical and joined to nearby ends.
// The other buttons place clean, labelled symbols (R1, C1, …) in free space; move them with the lasso.
// Works like the app's shapes: draw a part and keep the pen down for a moment at the end — it turns into a
// clean symbol of the standard size, lined up with the grid. Every part on the page comes out the same size
// and line width, so a whole circuit matches.
function run(ctx) {
  app.say('Draw a resistor, coil, two plates or a ground and hold the pen still at the end — it turns into a clean part');
}
function sens() { var s = +app.option('sensitivity'); return isNaN(s) ? 0.5 : s; }
function lw() { var w = +app.option('width'); return isNaN(w) || w <= 0 ? 2.2 : w; }
// the standard sizes, in grid squares of engineering paper (18.8 units)
var CELL = 18.82;
function cellOf(s) { return s && s.grid ? Math.min(s.grid.gx, s.grid.gy) : CELL; }

// ---------- geometry ----------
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
function at(f, t, o) { return [f.a[0] + f.ux * t + f.nx * o, f.a[1] + f.uy * t + f.ny * o]; }
function zig(f, n, amp) {
  var lead = f.L * 0.15, body = f.L - 2 * lead, out = [at(f, 0, 0), at(f, lead, 0)];
  for (var k = 0; k < n; k++) out.push(at(f, lead + body * (k + 0.5) / n, (k % 2 ? -1 : 1) * amp));
  out.push(at(f, lead + body, 0)); out.push(at(f, f.L, 0));
  return out;
}
function coil(f, n, amp) {
  var lead = f.L * 0.12, body = f.L - 2 * lead, r = body / n / 2, out = [at(f, 0, 0), at(f, lead, 0)];
  for (var k = 0; k < n; k++) {
    var c = lead + r * (2 * k + 1);
    for (var j = 0; j <= 12; j++) { var th = Math.PI - Math.PI * j / 12; out.push(at(f, c + r * Math.cos(th), -Math.min(amp, r * 1.3) * Math.sin(th))); }
  }
  out.push(at(f, f.L, 0));
  return out;
}
function mid(f) { return [(f.a[0] + f.b[0]) / 2, (f.a[1] + f.b[1]) / 2]; }
function parallel(f, g) { return Math.abs(f.ux * g.ux + f.uy * g.uy) > 0.94; }
function snapDir(f) {   // horizontal / vertical when close
  var ang = Math.atan2(f.uy, f.ux), d = Math.PI / 2, s = Math.round(ang / d) * d;
  return Math.abs(ang - s) < 0.21 ? s : ang;
}
function line(c, ang, half) { return [[c[0] - Math.cos(ang) * half, c[1] - Math.sin(ang) * half], [c[0] + Math.cos(ang) * half, c[1] + Math.sin(ang) * half]]; }

// ---------- drawing: hold at the end of a stroke ----------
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
// a standard part laid along the wire you drew: body centred on your bumps, leads out to your ends (on the grid)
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
function onHold(s) {
  if (!s.points || s.points.length < 2) return;
  var P = s.points, rec = s.recent || [], k = sens(), need = k >= 0.4 ? 3 : 4, W = lw();
  var m = analyze(P), F = m.f;
  if (F.L >= 30 && m.amp >= 3.5 && m.amp <= F.L * 0.45 && m.rev >= need) {
    var tipCut = 0.7 + (0.5 - k) * 0.3, steep = m.amp / m.spacing, adj = (0.5 - k) * 0.4, kind = null;
    if (m.back > F.L * (0.1 + (0.5 - k) * 0.1)) kind = 'Inductor';       // little loops
    else if (m.oneSide > 0.8) {
      if (m.tipN >= 2 && (m.tips < tipCut || (m.cuspN && m.cusps > m.tips * 1.2))) kind = 'Inductor';   // round bumps
      else if (m.tipN >= 2 && m.tips >= tipCut && steep >= 0.75 + adj) kind = 'Resistor';
    } else if (m.back < F.L * 0.1 && m.tips >= tipCut && steep >= 0.5 + adj) kind = 'Resistor';
    if (kind) return { replace: [{ points: laid(kind, F, m, s), width: W }], label: kind };
    return;
  }
  var f = straight(P);
  if (!f || f.L > 3.2 * cellOf(s)) return;          // long lines: the app's own line snapping makes the wire
  // short lines drawn one after another → capacitor / battery / ground
  var lines = [{ id: null, f: f }];
  for (var i = rec.length - 1; i >= 0 && lines.length < 3; i--) {
    var g = straight(rec[i].points);
    if (!g || g.L > 3.2 * cellOf(s) || !parallel(f, g)) break;
    var dm = Math.hypot(mid(f)[0] - mid(g)[0], mid(f)[1] - mid(g)[1]);
    if (dm > Math.max(f.L, g.L) * 0.9) break;
    lines.push({ id: rec[i].id, f: g });
  }
  if (lines.length < 2) return;
  var C = cellOf(s);
  var ang = lockAng(lines[0].f, s), nx = -Math.sin(ang), ny = Math.cos(ang);
  if (lines.length === 3) {
    var ord = lines.slice().sort(function (a, b) { return b.f.L - a.f.L; });
    var c0 = snapPt(mid(ord[0].f), s), c2 = mid(ord[2].f);
    if ((c2[0] - c0[0]) * nx + (c2[1] - c0[1]) * ny < 0) { nx = -nx; ny = -ny; }
    var gap = 0.4 * C, out = [0, 1, 2].map(function (j) { return { points: line([c0[0] + nx * gap * j, c0[1] + ny * gap * j], ang, C * (1 - 0.33 * j)), width: W }; });
    return { replace: out, remove: [lines[1].id, lines[2].id], label: 'Ground' };
  }
  var g2 = lines[1].f, m1 = mid(f), m2 = mid(g2), battery = Math.min(f.L, g2.L) / Math.max(f.L, g2.L) < 0.7;
  var cc = snapPt([(m1[0] + m2[0]) / 2, (m1[1] + m2[1]) / 2], s);
  var longer = f.L >= g2.L ? m1 : m2, sg = ((longer[0] - cc[0]) * nx + (longer[1] - cc[1]) * ny) >= 0 ? 1 : -1, sep = 0.25 * C;
  var p1 = line([cc[0] + nx * sep * sg, cc[1] + ny * sep * sg], ang, 0.95 * C);
  var p2 = line([cc[0] - nx * sep * sg, cc[1] - ny * sep * sg], ang, battery ? 0.5 * C : 0.95 * C);
  return { replace: [{ points: p1, width: W }, { points: p2, width: W }], remove: [lines[1].id], label: battery ? 'Battery' : 'Capacitor' };
}

// ---------- clean, labelled symbols in free space ----------
function rot(q, deg) { var a = (deg || 0) * Math.PI / 180, c = Math.cos(a), s = Math.sin(a); return [q[0] * c - q[1] * s, q[0] * s + q[1] * c]; }
function spot(ctx, prefix) {
  var fixed = typeof ctx.x === 'number' || typeof ctx.x === 'string', n = +(app.storage(prefix) || 0);
  if (prefix) app.storage(prefix, n + 1);
  if (fixed && ctx.tap) {       // tapped on the page: the part's middle goes there, on the grid
    var c = snapPt([+ctx.x, +ctx.y], ctx);
    return { x: c[0], y: c[1], n: n + 1, centered: true };
  }
  if (fixed) return { x: +ctx.x, y: +ctx.y, n: n + 1 };
  var r = app.call('read_page', { notebook: ctx.notebook, page: ctx.page });
  var m = /Lowest used y: (\d+)/.exec(r.text);
  return { x: 90, y: m ? +m[1] + 60 : 120, n: n + 1 };
}
function place(ctx, name, prefix, parts) {
  var p = spot(ctx, prefix), strokes = [];
  var k6 = parts.std ? 1 : PL / 120, dx = p.centered ? -PL / 2 : 0, ang = +ctx.rotate || 0;
  // tapped or dragged on the page: the part's middle is the spot, turned to the drag's direction
  for (var i = 0; i < parts.length; i++) strokes.push(parts[i].map(function (q) { q = rot([q[0] * k6 + dx, q[1] * k6], ang); return [p.x + q[0], p.y + q[1]]; }));
  app.call('draw', { notebook: ctx.notebook, page: ctx.page, strokes: strokes, width: lw() });
  if (prefix) {
    var lp = p.centered ? rot([0, -30], ang) : [46, -44], vert = Math.abs(Math.sin(ang * Math.PI / 180)) > 0.7;
    if (p.centered && vert) lp = [20, -8];
    app.call('handwrite', { notebook: ctx.notebook, page: ctx.page, x: p.x + lp[0] - (p.centered && !vert ? 8 : 0), y: p.y + lp[1] - (p.centered && !vert ? 8 : 0), text: prefix + p.n, size: 13 });
  }
  app.say(name + (prefix ? ' ' + prefix + p.n : '') + ' placed');
}
function circle(cx, cy, r) { var o = []; for (var k = 0; k <= 40; k++) { var t = k / 40 * 2 * Math.PI; o.push([cx + r * Math.cos(t), cy + r * Math.sin(t)]); } return o; }
// placed parts: 6 squares long (2-square body, 2-square leads), same as the ones you draw
var PL = 6 * CELL;
function std(kind) { var B = 2 * CELL; var r = [[[0, 0], [2 * CELL, 0]].concat((kind === 'R' ? zigBody(B, 0.4 * CELL) : coilBody(B, 4)).map(function (q) { return [q[0] + 3 * CELL, q[1]]; })).concat([[4 * CELL, 0], [PL, 0]])]; r.std = true; return r; }

function resistor(ctx)  { place(ctx, 'Resistor', 'R', std('R')); }
function inductor(ctx)  { place(ctx, 'Inductor', 'L', std('L')); }
function capacitor(ctx) { place(ctx, 'Capacitor', 'C', [[[0, 0], [52, 0]], [[52, -18], [52, 18]], [[68, -18], [68, 18]], [[68, 0], [120, 0]]]); }
function battery(ctx)   { place(ctx, 'Battery', 'V', [[[0, 0], [55, 0]], [[55, -22], [55, 22]], [[65, -11], [65, 11]], [[65, 0], [120, 0]], [[40, -26], [48, -26]], [[44, -30], [44, -22]]]); }
function source(ctx)    { place(ctx, 'Voltage source', 'V', [[[0, 0], [38, 0]], circle(60, 0, 22), [[82, 0], [120, 0]], [[54, -9], [66, -9]], [[60, -15], [60, -3]], [[54, 10], [66, 10]]]); }
function isource(ctx)   { place(ctx, 'Current source', 'I', [[[0, 0], [38, 0]], circle(60, 0, 22), [[82, 0], [120, 0]], [[48, 0], [72, 0]], [[64, -7], [72, 0], [64, 7]]]); }
function ground(ctx)    { place(ctx, 'Ground', '', [[[60, -30], [60, 0]], [[38, 0], [82, 0]], [[46, 8], [74, 8]], [[54, 16], [66, 16]]]); }
function diode(ctx)     { place(ctx, 'Diode', 'D', [[[0, 0], [45, 0]], [[45, -16], [45, 16], [75, 0], [45, -16]], [[75, -16], [75, 16]], [[75, 0], [120, 0]]]); }
function led(ctx)       { place(ctx, 'LED', 'D', [[[0, 0], [45, 0]], [[45, -16], [45, 16], [75, 0], [45, -16]], [[75, -16], [75, 16]], [[75, 0], [120, 0]], [[62, -20], [74, -32]], [[70, -32], [74, -32], [74, -28]], [[70, -16], [82, -28]], [[78, -28], [82, -28], [82, -24]]]); }
function sw(ctx)        { place(ctx, 'Switch', 'S', [[[0, 0], [40, 0]], circle(42, 0, 2.5), [[42, 0], [78, -22]], circle(80, 0, 2.5), [[82, 0], [120, 0]]]); }
function opamp(ctx)     { place(ctx, 'Op-amp', 'U', [[[30, -40], [30, 40], [100, 0], [30, -40]], [[0, -20], [30, -20]], [[0, 20], [30, 20]], [[100, 0], [130, 0]], [[36, -24], [46, -24]], [[36, 20], [46, 20]], [[41, 15], [41, 25]]]); }
function npn(ctx)       { place(ctx, 'NPN transistor', 'Q', [circle(60, 0, 28), [[20, 0], [48, 0]], [[48, -18], [48, 18]], [[48, -8], [72, -26]], [[48, 8], [72, 26]], [[64, 24], [72, 26], [68, 18]], [[72, -26], [72, -44]], [[72, 26], [72, 44]]]); }
function vcc(ctx)       { place(ctx, 'Supply rail', '', [[[60, 30], [60, 0]], [[45, 0], [75, 0]]]); }

// for Claude and other add-ons: place any part at x,y (left lead end), rotated 0/90/180/270
function place_part(a) {
  var fns = { resistor: resistor, capacitor: capacitor, inductor: inductor, battery: battery, source: source, voltage_source: source,
    current_source: isource, isource: isource, ground: ground, diode: diode, led: led, switch: sw, opamp: opamp, npn: npn, vcc: vcc };
  var f = fns[(a.part || '').toLowerCase()];
  if (!f) return 'Unknown part. Parts: ' + Object.keys(fns).join(', ');
  f(a); return 'Placed ' + a.part + ' at ' + a.x + ',' + a.y + '. Parts are ' + Math.round(PL) + ' long (leads at x and x+120 along the direction), drawn with rotation ' + (a.rotate || 0) + '.';
}
"""#, button: true, tools: [.init(name: "place_part", about: "Place a clean circuit part at x,y (start of its left lead), rotate 0/90/180/270. Parts: resistor, capacitor, inductor, battery, voltage_source, current_source, ground, diode, led, switch, opamp, npn, vcc. Parts are 120 long; connect them with draw_shape lines.", params: ["notebook": "Notebook (optional)", "page": "Page number", "part": "Part name", "x": "x", "y": "y", "rotate": "Degrees"])], on: true, buttons: [
            .init(name: "Resistor", symbol: "draw:resistor", function: "resistor", place: true),
            .init(name: "Capacitor", symbol: "draw:capacitor", function: "capacitor", place: true),
            .init(name: "Inductor", symbol: "draw:inductor", function: "inductor", place: true),
            .init(name: "Battery", symbol: "draw:battery", function: "battery", place: true),
            .init(name: "Voltage source", symbol: "draw:source", function: "source", place: true),
            .init(name: "Current source", symbol: "draw:isource", function: "isource", place: true),
            .init(name: "Diode", symbol: "draw:diode", function: "diode", place: true),
            .init(name: "LED", symbol: "draw:led", function: "led", place: true),
            .init(name: "Switch", symbol: "draw:switch", function: "sw", place: true),
            .init(name: "Op-amp", symbol: "draw:opamp", function: "opamp", place: true),
            .init(name: "NPN transistor", symbol: "draw:npn", function: "npn", place: true),
            .init(name: "Ground", symbol: "draw:ground", function: "ground", place: true),
            .init(name: "Supply rail", symbol: "draw:vcc", function: "vcc", place: true),
        ], builtin: true, options: [.init(key: "sensitivity", name: "Recognition sensitivity", min: 0, max: 1, value: 0.5), .init(key: "width", name: "Line width", min: 1, max: 5, value: 2.2)])
}

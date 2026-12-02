import Foundation

/// Add-ons that come with the app. Kept up to date on launch (your on/off choice is kept).
extension Addons {
    static let builtins: [Addon] = [
        Addon(id: "circuits", name: "Circuits", symbol: "draw:circuit",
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
        ], builtin: true, options: [.init(key: "sensitivity", name: "Recognition sensitivity", min: 0, max: 1, value: 0.5), .init(key: "width", name: "Line width", min: 1, max: 5, value: 2.2)]),
        Addon(id: "mechanics", name: "Mechanics", symbol: "scalemass",
              about: "Free body diagrams and statics: forces, moments, supports (pin, roller, fixed), beams, springs, pulleys, axes and dimension lines.",
              script: #"""
// Mechanics — free body diagrams and statics sketches. Each button places clean ink in free space
// (move it with the lasso, resize with the corner handle).
function rot(q, deg) { var a = (deg || 0) * Math.PI / 180, c = Math.cos(a), s = Math.sin(a); return [q[0] * c - q[1] * s, q[0] * s + q[1] * c]; }
function spot(ctx) {
  var fixed = typeof ctx.x === 'number' || typeof ctx.x === 'string';
  var r = app.call('read_page', { notebook: ctx.notebook, page: ctx.page });
  var m = /Lowest used y: (\d+)/.exec(r.text);
  return { x: fixed ? +ctx.x : 120, y: fixed ? +ctx.y : (m ? +m[1] + 70 : 140) };
}
function place(ctx, name, parts, labels) {
  var p = spot(ctx), strokes = [];
  for (var i = 0; i < parts.length; i++) strokes.push(parts[i].map(function (q) { q = rot(q, +ctx.rotate || 0); return [p.x + q[0], p.y + q[1]]; }));
  app.call('draw', { notebook: ctx.notebook, page: ctx.page, strokes: strokes, color: arguments[4] || 'black' });
  (labels || []).forEach(function (l) { app.call('handwrite', { notebook: ctx.notebook, page: ctx.page, x: p.x + l[0], y: p.y + l[1], text: l[2], size: 14, color: l[3] || 'black' }); });
  app.say(name + ' placed — move it with the lasso');
}
function arrow(x1, y1, x2, y2, h) {
  var a = Math.atan2(y2 - y1, x2 - x1); h = h || 12;
  return [[[x1, y1], [x2, y2]], [[x2 - h * Math.cos(a - 0.45), y2 - h * Math.sin(a - 0.45)], [x2, y2], [x2 - h * Math.cos(a + 0.45), y2 - h * Math.sin(a + 0.45)]]];
}
function arc(cx, cy, r, a0, a1, n) { var o = []; n = n || 24; for (var k = 0; k <= n; k++) { var t = a0 + (a1 - a0) * k / n; o.push([cx + r * Math.cos(t), cy + r * Math.sin(t)]); } return o; }
function hatch(x0, x1, y, down) { var o = []; for (var x = x0; x <= x1; x += 10) o.push([[x, y], [x - 8, y + (down ? 10 : -10)]]); return o; }

function force(ctx)  { place(ctx, 'Force', arrow(0, 0, 90, 0, 14), [[96, -12, 'F']]); }
function forceDown(ctx) { place(ctx, 'Force', arrow(40, -80, 40, 0, 14), [[48, -82, 'F']]); }
function moment(ctx) {
  var a = arc(40, 0, 32, -Math.PI * 0.85, Math.PI * 0.6), e = a[a.length - 1], b = a[a.length - 2], an = Math.atan2(e[1] - b[1], e[0] - b[0]);
  place(ctx, 'Moment', [a, [[e[0] - 12 * Math.cos(an - 0.45), e[1] - 12 * Math.sin(an - 0.45)], e, [e[0] - 12 * Math.cos(an + 0.45), e[1] - 12 * Math.sin(an + 0.45)]], [[37, -3], [43, 3]], [[43, -3], [37, 3]]], [[78, -30, 'M']]);
}
function pin(ctx)    { place(ctx, 'Pin support', [[[40, 0], [20, 34], [60, 34], [40, 0]], [[10, 34], [70, 34]]].concat(hatch(16, 70, 34, true)).concat([arc(40, 0, 4, 0, 2 * Math.PI, 16)])); }
function roller(ctx) { place(ctx, 'Roller', [[[40, 0], [22, 26], [58, 26], [40, 0]], arc(28, 32, 6, 0, 2 * Math.PI, 16), arc(52, 32, 6, 0, 2 * Math.PI, 16), [[10, 38], [70, 38]]].concat(hatch(16, 70, 38, true))); }
function fixed(ctx)  { var s = [[[0, -50], [0, 50]]]; for (var y = -45; y <= 50; y += 10) s.push([[0, y], [-10, y + 8]]); place(ctx, 'Fixed support', s); }
function beam(ctx)   { place(ctx, 'Beam', [[[0, 0], [300, 0], [300, 16], [0, 16], [0, 0]]]); }
function axes(ctx)   { place(ctx, 'Axes', arrow(0, 0, 70, 0, 10).concat(arrow(0, 0, 0, -70, 10)), [[74, -8, 'x'], [6, -86, 'y']]); }
function dimension(ctx) {
  place(ctx, 'Dimension', [[[0, -12], [0, 12]], [[200, -12], [200, 12]]].concat(arrow(100, 0, 0, 0, 10)).concat(arrow(100, 0, 200, 0, 10)), [[94, -26, 'L']]);
}
function spring(ctx) { var o = [[0, 0], [20, 0]]; for (var k = 0; k < 8; k++) o.push([28 + k * 10, k % 2 ? 12 : -12]); o.push([108, 0]); o.push([128, 0]); place(ctx, 'Spring', [o], [[54, -34, 'k']]); }
function pulley(ctx) { place(ctx, 'Pulley', [arc(40, 0, 28, 0, 2 * Math.PI, 40), arc(40, 0, 4, 0, 2 * Math.PI, 12), [[40, 0], [40, -60]], [[12, 0], [12, 90]], [[68, 0], [68, 90]]]); }
function weight(ctx) { place(ctx, 'Weight', arrow(40, 0, 40, 80, 14), [[48, 70, 'W = mg']]); }

function place_part(a) {
  var fns = { force: force, force_down: forceDown, weight: weight, moment: moment, pin: pin, roller: roller, fixed: fixed, beam: beam, spring: spring, pulley: pulley, axes: axes, dimension: dimension };
  var f = fns[(a.part || '').toLowerCase()];
  if (!f) return 'Unknown part. Parts: ' + Object.keys(fns).join(', ');
  f(a); return 'Placed ' + a.part + ' at ' + a.x + ',' + a.y + '.';
}
"""#, button: false, tools: [.init(name: "place_part", about: "Place a statics/FBD part at x,y, rotate in degrees. Parts: force, force_down, weight, moment, pin, roller, fixed, beam, spring, pulley, axes, dimension.", params: ["notebook": "Notebook (optional)", "page": "Page number", "part": "Part name", "x": "x", "y": "y", "rotate": "Degrees"])], on: true, buttons: [
            .init(name: "Force →", symbol: "arrow.right", function: "force", place: true),
            .init(name: "Force ↓", symbol: "arrow.down", function: "forceDown", place: true),
            .init(name: "Weight", symbol: "arrow.down.to.line.compact", function: "weight", place: true),
            .init(name: "Moment", symbol: "arrow.clockwise", function: "moment", place: true),
            .init(name: "Pin support", symbol: "triangle", function: "pin", place: true),
            .init(name: "Roller", symbol: "circle.bottomhalf.filled", function: "roller", place: true),
            .init(name: "Fixed support", symbol: "rectangle.portrait.lefthalf.filled", function: "fixed", place: true),
            .init(name: "Beam", symbol: "rectangle", function: "beam", place: true),
            .init(name: "Spring", symbol: "water.waves", function: "spring", place: true),
            .init(name: "Pulley", symbol: "circle.circle", function: "pulley", place: true),
            .init(name: "Axes", symbol: "arrow.up.right", function: "axes", place: true),
            .init(name: "Dimension", symbol: "arrow.left.and.right", function: "dimension", place: true),
        ], builtin: true),
        Addon(id: "logic", name: "Logic gates", symbol: "cpu",
              about: "Digital logic: AND, NAND, OR, NOR, XOR, NOT and buffer gates with leads.",
              script: #"""
// Logic gates — clean gate symbols with input and output leads, placed in free space.
function rot(q, deg) { var a = (deg || 0) * Math.PI / 180, c = Math.cos(a), s = Math.sin(a); return [q[0] * c - q[1] * s, q[0] * s + q[1] * c]; }
function spot(ctx) {
  var fixed = typeof ctx.x === 'number' || typeof ctx.x === 'string';
  var r = app.call('read_page', { notebook: ctx.notebook, page: ctx.page });
  var m = /Lowest used y: (\d+)/.exec(r.text);
  return { x: fixed ? +ctx.x : 120, y: fixed ? +ctx.y : (m ? +m[1] + 60 : 140) };
}
function place(ctx, name, parts) {
  var p = spot(ctx), strokes = [];
  for (var i = 0; i < parts.length; i++) strokes.push(parts[i].map(function (q) { q = rot(q, +ctx.rotate || 0); return [p.x + q[0], p.y + q[1]]; }));
  app.call('draw', { notebook: ctx.notebook, page: ctx.page, strokes: strokes });
  app.say(name + ' gate placed — move it with the lasso');
}
function arc(cx, cy, r, a0, a1, n) { var o = []; n = n || 24; for (var k = 0; k <= n; k++) { var t = a0 + (a1 - a0) * k / n; o.push([cx + r * Math.cos(t), cy + r * Math.sin(t)]); } return o; }
function bez(p0, p1, p2, n) { var o = []; n = n || 20; for (var k = 0; k <= n; k++) { var t = k / n, u = 1 - t; o.push([u * u * p0[0] + 2 * u * t * p1[0] + t * t * p2[0], u * u * p0[1] + 2 * u * t * p1[1] + t * t * p2[1]]); } return o; }
var IN = [[[0, -12], [30, -12]], [[0, 12], [30, 12]]];
function andBody() { return [[[30, -24], [50, -24]].concat(arc(50, 0, 24, -Math.PI / 2, Math.PI / 2)).concat([[30, 24], [30, -24]])]; }
function orBody(x) { x = x || 0; return [bez([30 + x, -24], [44 + x, 0], [30 + x, 24]), bez([30 + x, -24], [70 + x, -24], [86 + x, 0]), bez([30 + x, 24], [70 + x, 24], [86 + x, 0])]; }
function bubble(x) { return [arc(x + 5, 0, 5, 0, 2 * Math.PI, 14)]; }
function AND(ctx)  { place(ctx, 'AND', IN.concat(andBody()).concat([[[74, 0], [104, 0]]])); }
function NAND(ctx) { place(ctx, 'NAND', IN.concat(andBody()).concat(bubble(74)).concat([[[84, 0], [110, 0]]])); }
function OR(ctx)   { place(ctx, 'OR', [[[0, -12], [36, -12]], [[0, 12], [36, 12]]].concat(orBody()).concat([[[86, 0], [112, 0]]])); }
function NOR(ctx)  { place(ctx, 'NOR', [[[0, -12], [36, -12]], [[0, 12], [36, 12]]].concat(orBody()).concat(bubble(86)).concat([[[96, 0], [120, 0]]])); }
function XOR(ctx)  { place(ctx, 'XOR', [[[0, -12], [38, -12]], [[0, 12], [38, 12]], bez([22, -24], [36, 0], [22, 24])].concat(orBody(6)).concat([[[92, 0], [118, 0]]])); }
function NOT(ctx)  { place(ctx, 'NOT', [[[0, 0], [30, 0]], [[30, -20], [30, 20], [66, 0], [30, -20]]].concat(bubble(66)).concat([[[76, 0], [102, 0]]])); }
function BUF(ctx)  { place(ctx, 'Buffer', [[[0, 0], [30, 0]], [[30, -20], [30, 20], [66, 0], [30, -20]], [[66, 0], [96, 0]]]); }

function place_part(a) {
  var fns = { and: AND, nand: NAND, or: OR, nor: NOR, xor: XOR, not: NOT, buffer: BUF };
  var f = fns[(a.part || '').toLowerCase()];
  if (!f) return 'Unknown gate. Gates: ' + Object.keys(fns).join(', ');
  f(a); return 'Placed ' + a.part + ' gate at ' + a.x + ',' + a.y + ' (inputs on the left at y±12, output on the right).';
}
"""#, button: false, tools: [.init(name: "place_part", about: "Place a logic gate at x,y (left end of the inputs), rotate in degrees. Gates: and, nand, or, nor, xor, not, buffer.", params: ["notebook": "Notebook (optional)", "page": "Page number", "part": "Gate name", "x": "x", "y": "y", "rotate": "Degrees"])], on: true, buttons: [
            .init(name: "AND", symbol: "circle.lefthalf.filled", function: "AND", place: true),
            .init(name: "NAND", symbol: "circle.lefthalf.filled", function: "NAND", place: true),
            .init(name: "OR", symbol: "moon", function: "OR", place: true),
            .init(name: "NOR", symbol: "moon", function: "NOR", place: true),
            .init(name: "XOR", symbol: "moon.stars", function: "XOR", place: true),
            .init(name: "NOT", symbol: "play", function: "NOT", place: true),
            .init(name: "Buffer", symbol: "play", function: "BUF", place: true),
        ], builtin: true),
        Addon(id: "date_stamp", name: "Date stamp", symbol: "calendar.badge.clock", about: "Writes today's date in ink at the top right of the page.", script: #"""
function run(ctx) {
  var d = new Date();
  var s = d.toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' });
  app.call('handwrite', { notebook: ctx.notebook, page: ctx.page, x: 620, y: 24, text: s, size: 13, color: 'gray' });
  app.say('Stamped ' + s);
}
"""#, builtin: true),
        Addon(id: "box_it", name: "Box the title", symbol: "rectangle.dashed", about: "Draws a box around the first line of handwriting on the page.", script: #"""
function run(ctx) {
  var r = app.call('read_page', { notebook: ctx.notebook, page: ctx.page });
  var m = /\n  (\d+),(\d+),(\d+),(\d+): /.exec(r.text);
  if (!m) { app.say('No handwriting read on this page yet'); return; }
  app.call('draw_shape', { notebook: ctx.notebook, page: ctx.page, shape: 'rect', x1: +m[1] - 8, y1: +m[2] - 6, x2: +m[3] + 8, y2: +m[4] + 6, color: 'blue' });
}
"""#, builtin: true),
    ]
}

/*addon
{"id":"beams","name":"Beams and stress","symbol":"ruler","version":1,
"about":"Type a beam and its loads and get the reactions with the shear and moment diagrams. Also Mohr's circle, twist in a shaft, section properties, a labelled stress–strain curve and unit cells.",
"buttons":[
 {"name":"Shear and moment","symbol":"auto","function":"sm","group":"Beams","fields":[
  {"key":"L","name":"Length","value":"10","kind":"number"},
  {"key":"sup","name":"Held by","kind":"choice","choices":["Pin and roller","Wall on the left","Wall on the right"],"value":"Pin and roller"},
  {"key":"at","name":"Pin and roller at","value":"0, 10","hint":"where each one is, like 0, 10"},
  {"key":"loads","name":"Loads, one a line","kind":"lines","value":"P 10 at 4\nw 2 from 6 to 10","hint":"P 10 at 4 · w 2 from 6 to 10 · M 15 at 5"},
  {"key":"u","name":"Units","kind":"choice","choices":["kN, m","N, m","lb, ft","kip, ft"],"value":"kN, m"}]},
 {"name":"Section properties","symbol":"auto","function":"section","group":"Beams","fields":[
  {"key":"s","name":"Shape","kind":"choice","choices":["Rectangle","Circle","Tube","I beam"],"value":"Rectangle"},
  {"key":"b","name":"Width, or outside diameter","value":"50","kind":"number"},{"key":"h","name":"Height","value":"100","kind":"number"},
  {"key":"t","name":"Wall or flange thickness","value":"8","kind":"number"},{"key":"w","name":"Web thickness","value":"6","kind":"number"},{"key":"u","name":"Unit","kind":"choice","choices":["mm","in"],"value":"mm"}]},
 {"name":"Mohr's circle","symbol":"auto","function":"mohr","group":"Stress","fields":[
  {"key":"sx","name":"σ_x","value":"80","kind":"number"},{"key":"sy","name":"σ_y","value":"-20","kind":"number"},{"key":"t","name":"τ_xy","value":"30","kind":"number"},{"key":"u","name":"Unit","kind":"choice","choices":["MPa","ksi","psi"],"value":"MPa"}]},
 {"name":"Shaft in torsion","symbol":"auto","function":"shaft","group":"Stress","fields":[
  {"key":"T","name":"Torque (N·m)","value":"500","kind":"number"},{"key":"d","name":"Outside diameter (mm)","value":"40","kind":"number"},{"key":"di","name":"Inside diameter (mm)","value":"0","kind":"number"},{"key":"L","name":"Length (m)","value":"1.5","kind":"number"},{"key":"G","name":"Shear modulus (GPa)","value":"77","kind":"number"}]},
 {"name":"Stress–strain curve","symbol":"auto","function":"curve","group":"Materials","fields":[{"key":"k","name":"Material","kind":"choice","choices":["Ductile","Brittle","All three"],"value":"Ductile"}]},
 {"name":"Unit cell","symbol":"auto","function":"cell","group":"Materials","fields":[{"key":"k","name":"Lattice","kind":"choice","choices":["BCC","FCC","Simple cubic"],"value":"BCC"}]}]}
*/
var W = { width: 2.2 };
function near0(v) { return Math.abs(v) < 1e-9 ? 0 : v; }
// loads from text: P down is positive, w down is positive, M anticlockwise is positive
function parse(t, L) {
  var out = { P: [], w: [], M: [] };
  String(t || '').split(/\n|;/).forEach(function (l) {
    l = l.trim(); if (!l) return; var N = '(-?[\\d.]+)', m;
    if ((m = new RegExp('^w\\s*=?\\s*' + N + '(?:\\s*(?:to|-)\\s*' + N + ')?\\s*(?:from)\\s*' + N + '\\s*(?:to|-)\\s*' + N, 'i').exec(l))) { var a = +m[3], b = +m[4]; if (!(b > a)) throw new Error('“' + l + '”: it has to end after it starts'); out.w.push({ w0: +m[1], w1: m[2] === undefined ? +m[1] : +m[2], a: a, b: b }); }
    else if ((m = new RegExp('^P?\\s*=?\\s*' + N + '\\s*(?:at|@)\\s*' + N, 'i').exec(l))) out.P.push({ P: +m[1], x: +m[2] });
    else if ((m = new RegExp('^M\\s*=?\\s*' + N + '\\s*(?:at|@)\\s*' + N, 'i').exec(l))) out.M.push({ M: +m[1], x: +m[2] });
    else throw new Error('Can\'t read “' + l + '”. Write it like P 10 at 4');
  });
  out.P.concat(out.M).forEach(function (q) { if (q.x < 0 || q.x > L) throw new Error('A load at ' + q.x + ' is off the beam'); }); out.w.forEach(function (q) { if (q.a < 0 || q.b > L) throw new Error('A spread load runs off the beam'); });
  return out;
}
// force and moment about a point of a spread load between a and x
function part(q, x) { var e = Math.min(x, q.b); if (e <= q.a) return [0, 0]; var d = e - q.a, s = (q.w1 - q.w0) / (q.b - q.a), F = q.w0 * d + s * d * d / 2, Mo = q.w0 * d * d / 2 + s * d * d * d / 3; return [F, Mo + F * q.a]; }   // [force, force × distance from x = 0]
function solve(p) {
  var L = need(p.L, 'The length'); if (!(L > 0)) throw new Error('The length has to be more than 0');
  var ld = parse(p.loads, L), F = 0, Mo = 0;       // total down, and its moment about x = 0
  ld.P.forEach(function (q) { F += q.P; Mo += q.P * q.x; }); ld.w.forEach(function (q) { var r = part(q, q.b); F += r[0]; Mo += r[1]; });
  var c = 0; ld.M.forEach(function (q) { c += q.M; });
  var R = [], wall = null;
  if (/left/.test(p.sup)) { R = [{ x: 0, R: F }]; wall = { x: 0, M: near0(Mo - c) }; }
  else if (/right/.test(p.sup)) { R = [{ x: L, R: F }]; wall = { x: L, M: near0(-(F * L - Mo) - c) }; }
  else {
    var at = String(p.at || '').split(/[,; ]+/).filter(Boolean).map(Number); if (at.length !== 2 || at.some(isNaN) || at[0] === at[1]) throw new Error('Say where the pin and roller are, like 0, ' + L);
    if (at.some(function (v) { return v < 0 || v > L; })) throw new Error('A support is off the beam');
    var B = (Mo - c - F * at[0]) / (at[1] - at[0]); R = [{ x: at[0], R: near0(F - B), pin: true }, { x: at[1], R: near0(B) }];
  }
  // just left (s = -1) or just right (s = 1) of x
  function V(x, s) { var v = 0, e = 1e-9 * L * s; R.forEach(function (r) { if (r.x < x + e) v += r.R; }); ld.P.forEach(function (q) { if (q.x < x + e) v -= q.P; }); ld.w.forEach(function (q) { v -= part(q, x)[0]; }); return near0(v); }
  function M(x, s) { var m = 0, e = 1e-9 * L * s; R.forEach(function (r) { if (r.x < x + e) m += r.R * (x - r.x); }); ld.P.forEach(function (q) { if (q.x < x + e) m -= q.P * (x - q.x); }); ld.w.forEach(function (q) { var r = part(q, x); m -= r[0] * x - r[1]; }); ld.M.forEach(function (q) { if (q.x < x + e) m -= q.M; }); if (wall && wall.x < x + e) m -= wall.M; return Math.abs(m) < 1e-7 ? 0 : m; }
  var ks = [0, L]; R.forEach(function (r) { ks.push(r.x); }); ld.P.concat(ld.M).forEach(function (q) { ks.push(q.x); }); ld.w.forEach(function (q) { ks.push(q.a, q.b); });
  ks = ks.sort(function (a, b) { return a - b; }).filter(function (v, i, a) { return !i || v - a[i - 1] > 1e-9; });
  // where the shear crosses zero, the moment peaks
  var zs = []; for (var i = 1; i < ks.length; i++) { var a = ks[i - 1], b = ks[i], va = V(a, 1), vb = V(b, -1); if (va * vb < 0) { for (var k = 0; k < 60; k++) { var c2 = (a + b) / 2; if (V(c2, 1) * va > 0) a = c2; else b = c2; } zs.push((a + b) / 2); } }
  return { L: L, ld: ld, R: R, wall: wall, V: V, M: M, ks: ks, zs: zs };
}
function sm(p) {
  var s = solve(p), L = s.L, w = 400, X = function (x) { return x / L * w; }, u = String(p.u || 'kN, m').split(', '), f = u[0], l = u[1], B = { color: 'blue', width: 2 };
  // the beam and what's on it
  draw.rect(0, 0, w, 12, W);
  s.ld.w.forEach(function (q) { var mx = Math.max(Math.abs(q.w0), Math.abs(q.w1)) || 1, h0 = 30 * q.w0 / mx, h1 = 30 * q.w1 / mx, n = Math.max(2, Math.round((X(q.b) - X(q.a)) / 22)); draw.line(X(q.a), -Math.abs(h0), X(q.b), -Math.abs(h1), W); for (var i = 0; i <= n; i++) { var t = i / n, h = h0 + (h1 - h0) * t, x = X(q.a + (q.b - q.a) * t); if (Math.abs(h) > 5) { if (h > 0) draw.arrow(x, -h, x, 0, { width: 1.4, head: 7 }); else draw.arrow(x, 0, x, h, { width: 1.4, head: 7 }); } } draw.text((X(q.a) + X(q.b)) / 2, -43, (q.w0 === q.w1 ? fmt(q.w0) : fmt(q.w0) + ' to ' + fmt(q.w1)) + ' ' + f + '/' + l, { size: 11, align: 'center' }); });
  s.ld.P.forEach(function (q) { if (q.P >= 0) draw.arrow(X(q.x), -62, X(q.x), 0, { width: 2.4 }); else draw.arrow(X(q.x), 0, X(q.x), -62, { width: 2.4 }); draw.text(X(q.x), -74, fmt(Math.abs(q.P)) + ' ' + f, { size: 12, align: 'center' }); });
  s.ld.M.forEach(function (q) { draw.turn(X(q.x), 6, 22, q.M >= 0 ? 50 : 130, q.M >= 0 ? -260 : 260, W); draw.text(X(q.x) + 24, -18, fmt(Math.abs(q.M)) + ' ' + f + '·' + l, { size: 11 }); });
  if (s.wall) { var wx = X(s.wall.x), d = s.wall.x ? 1 : -1; draw.line(wx, -30, wx, 42, W); draw.hatch(wx, -30, wx, 42, d < 0 ? 1 : -1); }
  else s.R.forEach(function (r) { var x = X(r.x); if (r.pin) draw.closed([[x, 12], [x - 13, 34], [x + 13, 34]], W); else { draw.circle(x, 21, 9, W); } draw.line(x - 20, r.pin ? 34 : 31, x + 20, r.pin ? 34 : 31, { width: 1.6 }); });
  s.R.forEach(function (r, i) { var x = X(r.x), y = s.wall ? 50 : 40, up = r.R >= 0; if (r.R) { if (up) draw.arrow(x, y + 38, x, y, B); else draw.arrow(x, y, x, y + 38, B); } draw.text(x + 9, y + 24, fmt(Math.abs(r.R)) + ' ' + f, { size: 12, color: 'blue' }); });
  if (s.wall) draw.text(X(s.wall.x) + 9, 92, 'M = ' + fmt(Math.abs(s.wall.M)) + ' ' + f + '·' + l + (s.wall.M ? s.wall.M > 0 ? ' ↺'.replace('↺', 'ccw') : ' cw' : ''), { size: 12, color: 'blue' });
  // the two diagrams
  function diagram(y, h, fn, tag, unit, col) {
    var pts = [], lo = 0, hi = 0, marks = [];
    for (var i = 1; i < s.ks.length; i++) { var a = s.ks[i - 1], b = s.ks[i]; for (var k = 0; k <= 24; k++) { var x = a + (b - a) * k / 24, v = fn(x, k === 0 ? 1 : k === 24 ? -1 : 1); pts.push([x, v]); lo = Math.min(lo, v); hi = Math.max(hi, v); } }
    var span = (hi - lo) || 1, Y = function (v) { return y + (hi - v) / span * h; };
    var line = [[0, Y(0)]].concat(pts.map(function (q) { return [X(q[0]), Y(q[1])]; })).concat([[w, Y(0)]]);
    draw.path(line.concat([line[0]]), { width: 0.5, color: col, fill: col === 'blue' ? '#0b6bcb22' : '#e5484d22' }); draw.path(line, { width: 2, color: col }); draw.line(0, Y(0), w, Y(0), { width: 1.4 });
    draw.text(-10, Y(0), tag, { size: 15, align: 'right' }); draw.text(w + 10, Y(0), unit, { size: 11 });
    var xs = s.ks.concat(tag === 'M' ? s.zs : []); function add(x, v) { if (Math.abs(v) < span * 0.02) return; var px = X(x), py = Y(v) + (v > 0 ? -10 : 11), t = fmt(v), hw = draw.width(t, 11) / 2 + 3; if (marks.some(function (m) { return Math.abs(m[0] - px) < hw + m[2] && Math.abs(m[1] - py) < 15; })) return; marks.push([px, py, hw]); draw.text(px, py, t, { size: 11, align: 'center' }); }
    xs.forEach(function (x) { var a = fn(x, -1), b = fn(x, 1); if (x === 0) a = b; if (x === L) b = a; if (Math.abs(a) >= Math.abs(b)) { add(x, a); if (Math.abs(a - b) > span * 0.02) add(x, b); } else { add(x, b); if (Math.abs(a - b) > span * 0.02) add(x, a); } });
    return Y;
  }
  var y0 = 128; diagram(y0, 90, s.V, 'V', f, 'blue'); diagram(y0 + 138, 100, s.M, 'M', f + '·' + l, 'red');
  s.ks.forEach(function (x) { if (x > 0 && x < L) draw.line(X(x), 46, X(x), y0 + 240, { width: 0.8, dash: 'dot', color: 'gray' }); });
  s.zs.forEach(function (x) { draw.text(X(x), y0 + 108, 'V = 0 at ' + fmt(x) + ' ' + l, { size: 10, align: 'center', color: 'gray' }); });
  var best = [0, 0]; s.ks.concat(s.zs).forEach(function (x) { [-1, 1].forEach(function (d) { var v = (x === 0 && d < 0) || (x === L && d > 0) ? 0 : s.M(x, d); if (Math.abs(v) > Math.abs(best[0])) best = [v, x]; }); });
  draw.text(0, y0 + 268, 'Largest moment: ' + fmt(best[0]) + ' ' + f + '·' + l + ' at ' + fmt(best[1]) + ' ' + l, { size: 13 });
}
function section(p) {
  var b = need(p.b, 'The width'), h = need(p.h, 'The height'), t = need(p.t, 'The thickness'), tw = need(p.w, 'The web'), A, I, c, u = p.u || 'mm', out; if (b <= 0 || h <= 0 || t < 0 || tw < 0) throw new Error('Sizes have to be more than 0');
  var H = p.s === 'Circle' || p.s === 'Tube' ? b : h, k = 150 / Math.max(b, H), g = { width: 2.2, fill: '#0b6bcb18' };
  if (p.s === 'Circle') { A = Math.PI * b * b / 4; I = Math.PI * Math.pow(b, 4) / 64; c = b / 2; draw.circle(0, 0, b * k / 2, g); out = 'I = π d^4 / 64'; }
  else if (p.s === 'Tube') { var di = b - 2 * t; if (di <= 0) throw new Error('The wall is thicker than the tube'); A = Math.PI * (b * b - di * di) / 4; I = Math.PI * (Math.pow(b, 4) - Math.pow(di, 4)) / 64; c = b / 2; draw.circle(0, 0, b * k / 2, g); draw.circle(0, 0, di * k / 2, { width: 2.2, fill: '#ffffff' }); out = 'I = π (d_o^4 - d_i^4) / 64'; }
  else if (p.s === 'I beam') { var hw = h - 2 * t; if (hw <= 0 || tw >= b) throw new Error('Those thicknesses don\'t fit the beam'); A = 2 * b * t + hw * tw; I = (b * h * h * h - (b - tw) * hw * hw * hw) / 12; c = h / 2; var x = b * k / 2, y = h * k / 2, T = t * k, z = tw * k / 2; draw.closed([[-x, -y], [x, -y], [x, -y + T], [z, -y + T], [z, y - T], [x, y - T], [x, y], [-x, y], [-x, y - T], [-z, y - T], [-z, -y + T], [-x, -y + T]], g); out = 'I = (b h^3 - (b - t_w) h_w^3) / 12'; }
  else { A = b * h; I = b * h * h * h / 12; c = h / 2; draw.rect(-b * k / 2, -h * k / 2, b * k, h * k, g); out = 'I = b h^3 / 12'; }
  var X = b * k / 2, Y = H * k / 2; draw.line(-X - 18, 0, X + 18, 0, { width: 1.1, dash: 'dash', color: 'gray' }); draw.dim(-X, Y + 20, X, Y + 20, null, {}); draw.text(0, Y + 36, fmt(b) + ' ' + u, { size: 11, align: 'center' });
  if (p.s !== 'Circle' && p.s !== 'Tube') { draw.dim(X + 28, -Y, X + 28, Y, null, {}); draw.text(X + 38, 0, fmt(h) + ' ' + u, { size: 11 }); }
  lines(X + 110, -46, ['A = ' + fmt(A, 4) + ' ' + u + '^2', out + ' = ' + fmt(I, 4) + ' ' + u + '^4', 'c = ' + fmt(c, 4) + ' ' + u, 'S = I / c = ' + fmt(I / c, 4) + ' ' + u + '^3'], 12);
}
function mohr(p) {
  var sx = need(p.sx, 'σ_x'), sy = need(p.sy, 'σ_y'), t = need(p.t, 'τ_xy'), u = p.u || 'MPa', c = (sx + sy) / 2, R = Math.hypot((sx - sy) / 2, t); if (R < 1e-9) throw new Error('With equal stresses and no shear the circle is a point');
  var s1 = c + R, s2 = c - R, th = Math.atan2(2 * t, sx - sy) * 90 / Math.PI, k = 105 / R, zero = -c * k, lo = Math.min(-125, Math.max(-210, zero - 20)), hi = Math.max(140, Math.min(230, zero + 20)), X = function (s) { return (s - c) * k; };
  draw.arrow(lo, 0, hi, 0, { width: 1.8 }); draw.text(hi + 8, 0, 'σ', { size: 14 });
  var ax = zero > lo && zero < hi ? zero : lo; draw.arrow(ax, -128, ax, 132, { width: 1.8 }); draw.text(ax + 9, 128, 'τ', { size: 14 });
  draw.circle(0, 0, 105, { width: 2.4, color: 'blue' }); draw.dot(0, 0, 3.5);
  // the x face is drawn with shear down the page, so turning on the circle matches turning the element
  var A = [X(sx), t * k], B = [X(sy), -t * k]; draw.line(A[0], A[1], B[0], B[1], { width: 1.8, color: 'red' }); draw.dot(A[0], A[1], 4, { color: 'red' }); draw.dot(B[0], B[1], 4, { color: 'red' });
  draw.text(A[0] + (A[0] >= 0 ? 8 : -8), A[1] + (t >= 0 ? 14 : -14), 'X (' + fmt(sx) + ', ' + fmt(t) + ')', { size: 11, color: 'red', align: A[0] >= 0 ? 'left' : 'right' }); draw.text(B[0] + (B[0] >= 0 ? 8 : -8), B[1] + (t >= 0 ? -14 : 14), 'Y (' + fmt(sy) + ', ' + fmt(-t) + ')', { size: 11, color: 'red', align: B[0] >= 0 ? 'left' : 'right' });
  draw.dot(105, 0, 4); draw.dot(-105, 0, 4); draw.text(110, -14, 'σ_1', { size: 13 }); draw.text(-110, -14, 'σ_2', { size: 13, align: 'right' }); draw.line(0, 0, 0, -105, { width: 1.1, dash: 'dash', color: 'gray' }); draw.text(0, -118, 'τ_{max}', { size: 12, align: 'center' });
  if (Math.abs(th) > 2) { var d = Math.atan2(A[1], A[0]) * 180 / Math.PI; draw.arc(0, 0, 30, 0, d, { width: 1.3 }); draw.text(44 * Math.cos(d / 2 * Math.PI / 180), 44 * Math.sin(d / 2 * Math.PI / 180), '2θ', { size: 11, align: 'center' }); }
  lines(-150, 158, ['Center = (σ_x + σ_y) / 2 = ' + fmt(c) + ' ' + u, 'R = √((σ_x - σ_y)^2 / 4 + τ^2) = ' + fmt(R) + ' ' + u, 'σ_1 = ' + fmt(s1) + ' ' + u + ',  σ_2 = ' + fmt(s2) + ' ' + u, 'τ_{max} = ' + fmt(R) + ' ' + u + ',  θ_p = ' + fmt(th) + '°'], 12);
}
function shaft(p) {
  var T = need(p.T, 'The torque'), d = need(p.d, 'The diameter') / 1000, di = (num(p.di) || 0) / 1000, L = need(p.L, 'The length'), Gm = need(p.G, 'The shear modulus') * 1e9; if (di >= d || d <= 0) throw new Error('The inside diameter has to be smaller than the outside');
  var J = Math.PI * (Math.pow(d, 4) - Math.pow(di, 4)) / 32, tau = T * d / 2 / J, phi = T * L / (J * Gm);
  draw.line(0, -26, 250, -26, W); draw.line(0, 26, 250, 26, W); draw.ellipse(250, 0, 10, 26, W); draw.path(draw.arcPts(0, 0, 10, 26, 90, 270), W);
  if (di) draw.ellipse(250, 0, 10 * di / d, 26 * di / d, { width: 1.5 });
  draw.turn(288, 0, 26, 130, -240, { width: 2, color: 'blue' }); draw.text(322, -14, 'T = ' + fmt(T) + ' N·m', { size: 12, color: 'blue' }); draw.turn(-34, 0, 26, 50, 240, { width: 2, color: 'blue' }); draw.text(-68, -14, 'T', { size: 12, color: 'blue', align: 'right' });
  draw.dim(0, 48, 250, 48, null, {}); draw.text(125, 64, 'L = ' + fmt(L) + ' m', { size: 11, align: 'center' });
  lines(0, 94, ['J = π (d_o^4 - d_i^4) / 32 = ' + fmt(J * 1e12, 4) + ' mm^4', 'τ_{max} = T c / J = ' + fmt(tau / 1e6) + ' MPa', 'φ = T L / (J G) = ' + fmt(phi) + ' rad = ' + fmt(phi * 180 / Math.PI) + '°'], 12);
}
function curve(p) {
  var w = 340, h = 220; draw.arrow(0, 0, w + 20, 0, W); draw.arrow(0, 0, 0, -h - 20, W); draw.text(w + 28, 0, 'ε', { size: 14 }); draw.text(0, -h - 34, 'σ', { size: 14, align: 'center' });
  function spline(q) { var o = []; for (var i = 0; i < q.length - 1; i++) { var a = q[Math.max(0, i - 1)], b = q[i], c = q[i + 1], d = q[Math.min(q.length - 1, i + 2)]; for (var k = 0; k < 12; k++) { var t = k / 12, t2 = t * t, t3 = t2 * t; o.push([0, 1].map(function (j) { return 0.5 * (2 * b[j] + (c[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t2 + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t3); })); } } o.push(q[q.length - 1]); return o; }
  function cross(x, y, c) { draw.line(x - 6, y - 6, x + 6, y + 6, { width: 2, color: c }); draw.line(x - 6, y + 6, x + 6, y - 6, { width: 2, color: c }); }
  if (p.k === 'All three') {
    draw.path([[0, 0], [52, -205]], { width: 2.4, color: 'red' }); cross(52, -205, 'red'); draw.text(64, -208, 'Ceramic (brittle)', { size: 12, color: 'red' });
    draw.path([[0, 0], [30, -95]].concat(spline([[30, -95], [70, -125], [140, -152], [200, -148], [240, -125]])), { width: 2.4, color: 'blue' }); cross(240, -125, 'blue'); draw.text(150, -172, 'Metal (ductile)', { size: 12, color: 'blue' });
    draw.path(spline([[0, 0], [40, -30], [90, -42], [140, -38], [220, -40], [300, -52], [335, -66]]), { width: 2.4, color: 'green' }); cross(335, -66, 'green'); draw.text(250, -28, 'Polymer', { size: 12, color: 'green' }); return;
  }
  if (p.k === 'Brittle') { draw.path([[0, 0], [70, -190], [82, -208]], { width: 2.6, color: 'blue' }); cross(82, -208, 'blue'); draw.text(96, -208, 'Breaks with almost no yielding', { size: 12 }); draw.text(96, -80, 'Slope = E', { size: 12 }); draw.closed([[0, 0], [82, -208], [82, 0]], { width: 0.5, fill: '#0b6bcb18', color: 'blue' }); draw.text(96, -24, 'Small area: low toughness', { size: 11, color: 'gray' }); return; }
  var q = [[0, 0], [44, -130]].concat(spline([[44, -130], [66, -150], [110, -176], [180, -196], [240, -186], [290, -150]])); draw.path(q, { width: 2.6, color: 'blue' }); cross(290, -150, 'blue');
  var D = { width: 1.2, dash: 'dash', color: 'gray' }; draw.line(16, 0, 66, -148, D); draw.text(16, 12, '0.002', { size: 10, align: 'center' });
  draw.dot(64, -149, 3.5); draw.line(0, -149, 64, -149, D); draw.text(-8, -149, 'σ_y', { size: 13, align: 'right' }); draw.dot(180, -196, 3.5); draw.line(0, -196, 180, -196, D); draw.text(-8, -198, 'σ_{UTS}', { size: 13, align: 'right' });
  draw.text(72, -64, 'Slope = E', { size: 12 }); draw.text(298, -138, 'Fracture', { size: 12 }); draw.text(190, -210, 'Necking starts', { size: 11, color: 'gray' });
  draw.line(64, -149, 64, 0, D); draw.line(180, -196, 180, 0, D); draw.text(8, 32, 'Elastic', { size: 11 }); draw.text(122, 14, 'Strain hardening', { size: 11, align: 'center' }); draw.text(236, 14, 'Necking', { size: 11, align: 'center' });
}
function cell(p) {
  var s = 120, d = 48, P = function (x, y, z) { return [x * s + y * d, -z * s - y * d * 0.72]; }, L = { width: 1.9 }, H = { width: 1.2, dash: 'dash', color: 'gray' };
  function e(a, b, st) { var u = P(a[0], a[1], a[2]), v = P(b[0], b[1], b[2]); draw.line(u[0], u[1], v[0], v[1], st); }
  [[[0, 1, 0], [1, 1, 0]], [[0, 0, 0], [0, 1, 0]], [[0, 1, 0], [0, 1, 1]]].forEach(function (q) { e(q[0], q[1], H); });
  [[[0, 0, 0], [1, 0, 0]], [[1, 0, 0], [1, 1, 0]], [[1, 1, 0], [1, 1, 1]], [[0, 0, 0], [0, 0, 1]], [[1, 0, 0], [1, 0, 1]], [[0, 0, 1], [1, 0, 1]], [[1, 0, 1], [1, 1, 1]], [[1, 1, 1], [0, 1, 1]], [[0, 1, 1], [0, 0, 1]]].forEach(function (q) { e(q[0], q[1], L); });
  function atom(x, y, z, c) { var q = P(x, y, z); draw.circle(q[0], q[1], 9, { width: 1.6, color: c || 'blue', fill: c === 'red' ? '#f9d2d3' : '#cfe3f7' }); }
  for (var i = 0; i < 8; i++) atom(i & 1, (i >> 1) & 1, i >> 2);
  var k = p.k || 'BCC'; if (k === 'BCC') atom(0.5, 0.5, 0.5, 'red'); if (k === 'FCC') [[0.5, 0.5, 0], [0.5, 1, 0.5], [0, 0.5, 0.5], [0.5, 0.5, 1], [0.5, 0, 0.5], [1, 0.5, 0.5]].forEach(function (q) { atom(q[0], q[1], q[2], 'red'); });
  draw.dim(0, 22, s, 22, null, {}); draw.text(s / 2, 38, 'a', { size: 13, align: 'center' });
  var F = { 'BCC': ['BCC: 2 atoms a cell', 'a = 4R / √3', 'Neighbors: 8', 'Packing: 0.68', 'Fe (room temp), Cr, W'], 'FCC': ['FCC: 4 atoms a cell', 'a = 2R √2', 'Neighbors: 12', 'Packing: 0.74', 'Al, Cu, Ni, Au'], 'Simple cubic': ['Simple cubic: 1 atom a cell', 'a = 2R', 'Neighbors: 6', 'Packing: 0.52', 'Po'] }[k];
  lines(205, -128, F, 12);
}

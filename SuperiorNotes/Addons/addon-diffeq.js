/*addon
{"id":"diffeq","name":"Differential equations","symbol":"waveform.path","version":1,
"about":"Type an equation and get its slope field with solution curves, a phase portrait, the motion of a spring and mass, or an Euler table worked out row by row.",
"buttons":[
 {"name":"Slope field","symbol":"auto","function":"field","group":"Draw","fields":[
  {"key":"f","name":"dy/dx =","value":"x - y"},{"key":"x","name":"x from, to","value":"-4, 4"},{"key":"y","name":"y from, to","value":"-4, 4"},{"key":"s","name":"Solutions through","value":"0,1; 0,-2","hint":"points, like 0,1; 0,-2"}]},
 {"name":"Phase portrait","symbol":"auto","function":"phase","group":"Draw","fields":[
  {"key":"f","name":"x' =","value":"y"},{"key":"g","name":"y' =","value":"-x - 0.5y"},{"key":"x","name":"x from, to","value":"-4, 4"},{"key":"y","name":"y from, to","value":"-4, 4"},{"key":"s","name":"Start from","value":"3,0; -3,2; 0,-3"}]},
 {"name":"Spring and mass","symbol":"auto","function":"spring","group":"Draw","fields":[
  {"key":"m","name":"Mass m","value":"1","kind":"number"},{"key":"c","name":"Damping c","value":"0.6","kind":"number"},{"key":"k","name":"Spring k","value":"4","kind":"number"},{"key":"x0","name":"Starts at x(0)","value":"1","kind":"number"},{"key":"v0","name":"Speed x'(0)","value":"0","kind":"number"}]},
 {"name":"Step by step table","symbol":"tablecells","function":"table","group":"Work out","fields":[
  {"key":"m","name":"Method","kind":"choice","choices":["Euler","Improved Euler","Runge-Kutta 4"],"value":"Euler"},{"key":"f","name":"dy/dx =","value":"x + y"},{"key":"x0","name":"Starts at x","value":"0","kind":"number"},{"key":"y0","name":"where y is","value":"1","kind":"number"},{"key":"h","name":"Step h","value":"0.1","kind":"number"},{"key":"n","name":"Steps","value":"5","kind":"number"}]}]}
*/
function range(t, w) { var q = String(t).split(/,| to /).map(num); if (q.length !== 2 || !isFinite(q[0]) || !isFinite(q[1]) || q[0] >= q[1]) throw new Error(w + ': write the two ends, like -4, 4'); return q; }
function points(t) { return String(t || '').split(/;|\n/).map(function (s) { return s.replace(/[()]/g, '').split(',').map(num); }).filter(function (q) { return q.length === 2 && isFinite(q[0]) && isFinite(q[1]); }).slice(0, 12); }
function rk(f, y, h) { var add = function (a, b, k) { return a.map(function (v, i) { return v + b[i] * k; }); }, a = f(y), b = f(add(y, a, h / 2)), c = f(add(y, b, h / 2)), d = f(add(y, c, h)); return y.map(function (v, i) { return v + h / 6 * (a[i] + 2 * b[i] + 2 * c[i] + d[i]); }); }
var COL = ['blue', 'red', 'green', 'purple', 'orange', 'teal'];
function field(p) {
  var f = calc(p.f), X = range(p.x, 'x'), Y = range(p.y, 'y'); f({ x: X[0] + 0.1234, y: Y[0] + 0.1234 });
  var w = 360, h = 300, n = 17, m = 15, a = axes({ w: w, h: h, xmin: X[0], xmax: X[1], ymin: Y[0], ymax: Y[1], xlabel: 'x', ylabel: 'y' }), sx = w / (X[1] - X[0]), sy = h / (Y[1] - Y[0]), L = Math.min(w / n, h / m) * 0.36;
  for (var i = 0; i < n; i++) for (var j = 0; j < m; j++) { var x = X[0] + (i + 0.5) / n * (X[1] - X[0]), y = Y[0] + (j + 0.5) / m * (Y[1] - Y[0]), s = f({ x: x, y: y }); if (isNaN(s)) continue; var t = isFinite(s) ? Math.atan2(s * sy, sx) : Math.PI / 2, c = Math.cos(t) * L, d = Math.sin(t) * L; draw.line(a.X(x) - c, a.Y(y) + d, a.X(x) + c, a.Y(y) - d, { width: 1.1, color: 'gray' }); }
  points(p.s).forEach(function (q, k) {
    var g = function (v) { return [1, f({ x: v[0], y: v[1] })]; }, all = [];
    [-1, 1].forEach(function (dir) { var v = q.slice(), o = [v], st = (X[1] - X[0]) / 400 * dir; for (var i = 0; i < 900; i++) { var nx = rk(g, v, st); if (!isFinite(nx[1]) || Math.abs(nx[1]) > 1e6) break; v = nx; o.push(v); if (v[0] < X[0] || v[0] > X[1]) break; if (v[1] < Y[0] - 3 * (Y[1] - Y[0]) || v[1] > Y[1] + 3 * (Y[1] - Y[0])) break; } all = dir < 0 ? o.reverse() : all.concat(o.slice(1)); });
    a.curve(thin(all), { width: 2.3, color: COL[k % 6] }); if (q[0] >= X[0] && q[0] <= X[1] && q[1] >= Y[0] && q[1] <= Y[1]) draw.dot(a.X(q[0]), a.Y(q[1]), 4, { color: COL[k % 6] });
  });
  draw.text(w / 2, h + (Y[0] >= 0 ? 34 : 20), 'dy/dx = ' + p.f, { size: 14, align: 'center' });
}
function thin(o) { return o.length > 200 ? o.filter(function (_, i) { return i % 4 === 0 || i === o.length - 1; }) : o; }
function phase(p) {
  var f = calc(p.f), g = calc(p.g), X = range(p.x, 'x'), Y = range(p.y, 'y'); f({ x: 0.3, y: 0.3, t: 0 }); g({ x: 0.3, y: 0.3, t: 0 });
  var w = 340, h = 300, n = 13, m = 12, a = axes({ w: w, h: h, xmin: X[0], xmax: X[1], ymin: Y[0], ymax: Y[1], xlabel: 'x', ylabel: 'y' }), sx = w / (X[1] - X[0]), sy = h / (Y[1] - Y[0]), L = Math.min(w / n, h / m) * 0.36, F = function (v) { var q = { x: v[0], y: v[1], t: 0 }; return [f(q), g(q)]; };
  for (var i = 0; i < n; i++) for (var j = 0; j < m; j++) { var v = [X[0] + (i + 0.5) / n * (X[1] - X[0]), Y[0] + (j + 0.5) / m * (Y[1] - Y[0])], d = F(v), u = d[0] * sx, z = -d[1] * sy, q = Math.hypot(u, z); if (!(q > 1e-9) || !isFinite(q)) continue; u *= L / q; z *= L / q; draw.arrow(a.X(v[0]) - u, a.Y(v[1]) - z, a.X(v[0]) + u, a.Y(v[1]) + z, { width: 1, head: 4.5, color: 'gray' }); }
  points(p.s).forEach(function (q, k) {
    var v = q.slice(), o = [v], far = 0; for (var i = 0; i < 1600 && far < 40; i++) { var d = F(v), sp = Math.hypot(d[0] * sx, d[1] * sy); if (sp < 1e-4) break; v = rk(F, v, Math.min(0.06, 2.5 / sp)); if (!isFinite(v[0]) || !isFinite(v[1])) break; o.push(v); if (v[0] < X[0] || v[0] > X[1] || v[1] < Y[0] || v[1] > Y[1]) far++; }
    a.curve(thin(o), { width: 2.2, color: COL[k % 6] }); draw.dot(a.X(q[0]), a.Y(q[1]), 4, { color: COL[k % 6] });
  });
  var y0 = h + 22 + (Y[0] >= 0 ? 12 : 0); draw.text(0, y0, "x' = " + p.f, { size: 13 }); draw.text(0, y0 + 24, "y' = " + p.g, { size: 13 });
  // a linear system says what kind of point the origin is
  var A = F([1, 0]), B = F([0, 1]), O = F([0, 0]), S = F([2, 3]), lin = Math.hypot(O[0], O[1]) < 1e-9 && Math.hypot(S[0] - 2 * A[0] - 3 * B[0], S[1] - 2 * A[1] - 3 * B[1]) < 1e-6;
  if (lin) { var tr = A[0] + B[1], de = A[0] * B[1] - B[0] * A[1], D = tr * tr - 4 * de, kind = de < -1e-9 ? 'Saddle point' : Math.abs(de) < 1e-9 ? 'A whole line of resting points' : Math.abs(tr) < 1e-9 ? 'Center' : (tr < 0 ? 'Stable ' : 'Unstable ') + (D < -1e-9 ? 'spiral' : 'node'); draw.text(w, y0, kind, { size: 13, align: 'right' }); var r = D >= 0 ? [(tr + Math.sqrt(D)) / 2, (tr - Math.sqrt(D)) / 2].map(function (v) { return fmt(v); }).join(', ') : fmt(tr / 2) + ' ± ' + fmt(Math.sqrt(-D) / 2) + 'i'; draw.text(w, y0 + 24, 'λ = ' + r.replace(/^0 ± /, '± '), { size: 13, align: 'right' }); }
}
function spring(p) {
  var m = need(p.m, 'The mass'), c = need(p.c, 'The damping'), k = need(p.k, 'The spring'), x0 = need(p.x0, 'The start'), v0 = need(p.v0, 'The speed'); if (m <= 0 || k <= 0 || c < 0) throw new Error('Mass and spring have to be more than 0');
  var wn = Math.sqrt(k / m), z = c / (2 * Math.sqrt(k * m)), x, eq, wd = wn * Math.sqrt(Math.abs(1 - z * z));
  if (Math.abs(z - 1) < 1e-6) { var b = v0 + wn * x0; x = function (t) { return (x0 + b * t) * Math.exp(-wn * t); }; eq = 'x(t) = (' + fmt(x0) + sg(b) + 't) e^{-' + fmt(wn) + 't}'; }
  else if (z < 1) { var B = (v0 + z * wn * x0) / wd; x = function (t) { return Math.exp(-z * wn * t) * (x0 * Math.cos(wd * t) + B * Math.sin(wd * t)); }; eq = 'x(t) = ' + (z > 1e-9 ? 'e^{-' + fmt(z * wn) + 't} (' : '') + fmt(x0) + ' cos ' + fmt(wd) + 't' + sg(B) + ' sin ' + fmt(wd) + 't' + (z > 1e-9 ? ')' : ''); }
  else { var r1 = -z * wn + wd, r2 = -z * wn - wd, A = (v0 - r2 * x0) / (r1 - r2), C = x0 - A; x = function (t) { return A * Math.exp(r1 * t) + C * Math.exp(r2 * t); }; eq = 'x(t) = ' + fmt(A) + ' e^{' + fmt(r1) + 't}' + sg(C) + ' e^{' + fmt(r2) + 't}'; }
  function sg(v) { return (v < 0 ? ' - ' : ' + ') + fmt(Math.abs(v)); }
  var T = z < 1 ? Math.min(6 * 2 * Math.PI / wd, Math.max(2.5 * 2 * Math.PI / wd, z > 0.02 ? 4.5 / (z * wn) : 0)) : 6 / Math.abs(-z * wn + (z > 1 ? wd : 0)), q = [], hi = 0; for (var i = 0; i <= 360; i++) { var t = T * i / 360, v = x(t); q.push([t, v]); hi = Math.max(hi, Math.abs(v)); } hi = hi * 1.12 || 1;
  // the picture of it
  draw.line(0, -24, 0, 24, { width: 2.2 }); draw.hatch(0, -24, 0, 24, 1); var s = [[0, -11], [12, -11]]; for (var j = 0; j < 8; j++) s.push([17 + j * 7, j % 2 ? -4 : -18]); s.push([75, -11], [90, -11]); draw.path(s, { width: 1.8 });
  draw.line(0, 13, 36, 13, { width: 1.8 }); draw.path([[62, 5], [36, 5], [36, 21], [62, 21]], { width: 1.8 }); draw.line(52, 8, 52, 18, { width: 1.8 }); draw.line(52, 13, 90, 13, { width: 1.8 }); draw.rect(90, -24, 52, 48, { width: 2.2 }); draw.text(116, 0, 'm', { size: 14, align: 'center' }); draw.text(44, -28, 'k', { size: 12, align: 'center' }); draw.text(48, 33, 'c', { size: 12, align: 'center' }); draw.arrow(142, 0, 176, 0, { width: 1.8, color: 'blue' }); draw.text(182, 0, 'x', { size: 13, color: 'blue' });
  lines(214, -26, ['ω_n = √(k/m) = ' + fmt(wn) + ' rad/s', 'ζ = c / (2√(km)) = ' + fmt(z), z < 1e-9 ? 'No damping: it never stops' : z < 1 - 1e-6 ? 'Underdamped, ω_d = ' + fmt(wd) + ' rad/s' : z > 1 + 1e-6 ? 'Overdamped' : 'Critically damped'], 12, 22);
  var a = axes({ y: 82, w: 380, h: 190, xmin: 0, xmax: T, ymin: -hi, ymax: hi, xlabel: 't', ylabel: 'x(t)' });
  if (z > 0.01 && z < 1) { var R = Math.hypot(x0, (v0 + z * wn * x0) / wd); [1, -1].forEach(function (d) { a.curve(q.filter(function (_, i) { return i % 6 === 0; }).map(function (e) { return [e[0], d * R * Math.exp(-z * wn * e[0])]; }), { width: 1.1, dash: 'dash', color: 'gray' }); }); }
  a.curve(q, { width: 2.3, color: 'blue' }); draw.text(0, 302, eq, { size: 14 });
}
function table(p) {
  var f = calc(p.f), x = need(p.x0, 'x'), y = need(p.y0, 'y'), h = need(p.h, 'The step'), n = Math.max(1, Math.min(20, Math.round(need(p.n, 'Steps')))), m = p.m || 'Euler', g = function (a, b) { return f({ x: a, y: b }); }, rows = [], x0 = x;
  var head = m === 'Euler' ? ['n', 'x_n', 'y_n', 'f(x_n, y_n)', 'y_{n+1}'] : m === 'Improved Euler' ? ['n', 'x_n', 'y_n', 'k_1', 'k_2', 'y_{n+1}'] : ['n', 'x_n', 'y_n', 'k_1', 'k_2', 'k_3', 'k_4', 'y_{n+1}'];
  for (var i = 0; i < n; i++) { x = x0 + i * h; var a = g(x, y), r = [String(i), fmt(x, 5), fmt(y, 5)], ny; if (m === 'Euler') { ny = y + h * a; r.push(fmt(a, 5)); } else if (m === 'Improved Euler') { var b = g(x + h, y + h * a); ny = y + h / 2 * (a + b); r.push(fmt(a, 5), fmt(b, 5)); } else { var k2 = g(x + h / 2, y + h / 2 * a), k3 = g(x + h / 2, y + h / 2 * k2), k4 = g(x + h, y + h * k3); ny = y + h / 6 * (a + 2 * k2 + 2 * k3 + k4); r.push(fmt(a, 5), fmt(k2, 5), fmt(k3, 5), fmt(k4, 5)); } r.push(fmt(ny, 5)); rows.push(r); y = ny; }
  var all = [head].concat(rows), W = head.map(function (_, c) { return Math.max.apply(null, all.map(function (r) { return draw.width(r[c], 12); })) + 22; }), tot = W.reduce(function (s, v) { return s + v; }, 0), H = 26;
  draw.text(0, 0, 'dy/dx = ' + p.f + ',  y(' + fmt(x0) + ') = ' + fmt(+num(p.y0)) + ',  h = ' + fmt(h), { size: 13 }); draw.text(0, 26, m === 'Euler' ? 'y_{n+1} = y_n + h f(x_n, y_n)' : m === 'Improved Euler' ? 'y_{n+1} = y_n + (h/2)(k_1 + k_2)' : 'y_{n+1} = y_n + (h/6)(k_1 + 2k_2 + 2k_3 + k_4)', { size: 12 });
  all.forEach(function (r, i) { var cx = 0, cy = 62 + i * H; r.forEach(function (t, c) { draw.text(cx + W[c] / 2, cy, t, { size: 12, align: 'center' }); cx += W[c]; }); draw.line(0, cy + H / 2, tot, cy + H / 2, { width: i ? 0.8 : 1.8, color: i ? '#c7c7cc' : undefined }); });
  var e = 62 + all.length * H + 10; draw.text(0, e, 'y(' + fmt(x0 + n * h, 5) + ') ≈ ' + fmt(y, 5), { size: 14 }); draw.rect(-8, e - 15, draw.width('y(' + fmt(x0 + n * h, 5) + ') ≈ ' + fmt(y, 5), 14) + 16, 30, { width: 1.8, color: 'blue' });
}

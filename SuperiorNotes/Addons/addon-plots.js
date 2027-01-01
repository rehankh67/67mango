/*addon
{"id":"plots","name":"Tables and plots","symbol":"chart.xyaxis.line","version":1,
"about":"Paste numbers and get a neat table or a plot with its best-fit line, equation and R². Also averages with their uncertainty, and blank tables and axes to fill in by hand.",
"buttons":[
 {"name":"Plot data","symbol":"auto","function":"plot","group":"From numbers","fields":[
  {"key":"d","name":"Points, one a line","kind":"lines","value":"1, 2.2\n2, 3.9\n3, 6.1\n4, 8.0\n5, 9.8","hint":"x, y on each line"},
  {"key":"k","name":"Show","kind":"choice","choices":["Points","Points and lines","Bars"],"value":"Points"},
  {"key":"fit","name":"Best fit","kind":"choice","choices":["Line","Curve (x²)","Exponential","Power","None"],"value":"Line"},
  {"key":"x","name":"Across","value":"x"},{"key":"y","name":"Up","value":"y"},{"key":"grid","name":"Grid lines","kind":"switch","value":"1"}]},
 {"name":"Table from text","symbol":"auto","function":"table","group":"From numbers","fields":[
  {"key":"d","name":"Rows","kind":"lines","value":"Trial, Force (N), Stretch (cm)\n1, 2.0, 4.1\n2, 4.0, 8.0\n3, 6.0, 12.2","hint":"commas or tabs between columns"},{"key":"head","name":"First row is the heading","kind":"switch","value":"1"}]},
 {"name":"Average and uncertainty","symbol":"plusminus","function":"stats","group":"From numbers","fields":[{"key":"d","name":"Measurements","kind":"lines","value":"9.79, 9.83, 9.81, 9.78, 9.84"},{"key":"u","name":"Unit","value":"m/s^2"}]},
 {"name":"Blank table","symbol":"auto","function":"blank","group":"To fill in","fields":[{"key":"r","name":"Rows","value":"5","kind":"number"},{"key":"c","name":"Columns","value":"4","kind":"number"},{"key":"w","name":"Column width","value":"100","kind":"number"},{"key":"h","name":"Row height","value":"32","kind":"number"}]},
 {"name":"Blank axes","symbol":"auto","function":"blankAxes","group":"To fill in","fields":[{"key":"q","name":"Shape","kind":"choice","choices":["Right and up","All four sides"],"value":"Right and up"},{"key":"x","name":"Across","value":"x"},{"key":"y","name":"Up","value":"y"},{"key":"grid","name":"Grid lines","kind":"switch","value":"0"}]}]}
*/
function pairs(t) { var o = [], bad = null; String(t || '').split(/\n|;/).forEach(function (l) { l = l.trim(); if (!l) return; var q = l.split(/\s*[,\t]\s*|\s+/).map(num); if (q.length < 2 || !isFinite(q[0]) || !isFinite(q[1])) { if (o.length) bad = l; return; } o.push([q[0], q[1]]); }); if (bad) throw new Error('Can\'t read “' + bad + '”: write x, y'); if (o.length < 2) throw new Error('Give at least two points, one on each line'); if (o.length > 400) throw new Error('Up to 400 points'); return o; }
function lsq(P, deg) { var n = deg + 1, A = []; for (var i = 0; i < n; i++) { A.push([]); for (var j = 0; j < n; j++) A[i].push(P.reduce(function (s, q) { return s + Math.pow(q[0], i + j); }, 0)); A[i].push(P.reduce(function (s, q) { return s + q[1] * Math.pow(q[0], i); }, 0)); } for (i = 0; i < n; i++) { var m = i; for (j = i + 1; j < n; j++) if (Math.abs(A[j][i]) > Math.abs(A[m][i])) m = j; var t = A[i]; A[i] = A[m]; A[m] = t; if (Math.abs(A[i][i]) < 1e-12) return null; for (j = 0; j < n; j++) if (j !== i) { var f = A[j][i] / A[i][i]; for (var k = i; k <= n; k++) A[j][k] -= f * A[i][k]; } } return A.map(function (r, i) { return r[n] / r[i]; }); }
function sg(v) { return (v < 0 ? ' - ' : ' + ') + fmt(Math.abs(v), 4); }
function fit(P, k) {
  var c, f, t; if (/^None/.test(k)) return null;
  if (k === 'Exponential' || k === 'Power') { if (P.some(function (q) { return q[1] <= 0 || (k === 'Power' && q[0] <= 0); })) throw new Error(k + ' needs every value above 0'); c = lsq(P.map(function (q) { return [k === 'Power' ? Math.log(q[0]) : q[0], Math.log(q[1])]; }), 1); if (!c) return null; var A = Math.exp(c[0]); f = k === 'Power' ? function (x) { return A * Math.pow(x, c[1]); } : function (x) { return A * Math.exp(c[1] * x); }; t = k === 'Power' ? 'y = ' + fmt(A, 4) + ' x^{' + fmt(c[1], 4) + '}' : 'y = ' + fmt(A, 4) + ' e^{' + fmt(c[1], 4) + 'x}'; }
  else { c = lsq(P, k === 'Line' ? 1 : 2); if (!c) throw new Error('These points don\'t make a ' + (k === 'Line' ? 'line' : 'curve') + ': use more different x values'); f = function (x) { return c[0] + c[1] * x + (c[2] || 0) * x * x; }; t = c.length === 3 ? 'y = ' + fmt(c[2], 4) + ' x^2' + sg(c[1]) + ' x' + sg(c[0]) : 'y = ' + fmt(c[1], 4) + ' x' + sg(c[0]); }
  var m = P.reduce(function (s, q) { return s + q[1]; }, 0) / P.length, tot = 0, res = 0; P.forEach(function (q) { tot += (q[1] - m) * (q[1] - m); res += (q[1] - f(q[0])) * (q[1] - f(q[0])); }); return { f: f, t: t, r2: tot < 1e-15 ? 1 : 1 - res / tot };
}
function span(v, zero) { var lo = Math.min.apply(null, v), hi = Math.max.apply(null, v); if (lo === hi) { lo -= 1; hi += 1; } var d = (hi - lo) * 0.07; var a = lo >= 0 && (zero || lo < (hi - lo) * 0.5) ? 0 : lo - d, b = hi <= 0 && zero ? 0 : hi + d; return [a, b]; }
function plot(p) {
  var P = pairs(p.d), bars = p.k === 'Bars', F = bars ? null : fit(P, p.fit || 'Line'), xs = P.map(function (q) { return q[0]; }), sx = span(xs, false), sy = span(P.map(function (q) { return q[1]; }), bars);
  if (bars) { var d = xs.slice().sort(function (a, b) { return a - b; }), gap = 1e99; for (var i = 1; i < d.length; i++) if (d[i] - d[i - 1] > 1e-12) gap = Math.min(gap, d[i] - d[i - 1]); if (gap > 1e98) gap = 1; sx = [d[0] - gap * 0.7, d[d.length - 1] + gap * 0.7]; }
  var a = axes({ w: 380, h: 240, xmin: sx[0], xmax: sx[1], ymin: sy[0], ymax: sy[1], ylabel: p.y, grid: +p.grid, edge: !bars }); draw.text(190, 268, p.x || '', { size: 13, align: 'center' });
  if (bars) P.forEach(function (q) { var w = gap * 0.34, x0 = a.X(q[0] - w), x1 = a.X(q[0] + w); draw.rect(x0, a.Y(Math.max(0, q[1])), x1 - x0, Math.abs(a.Y(q[1]) - a.Y(0)), { width: 1.6, color: 'blue', fill: '#0b6bcb33' }); });
  if (F) { var o = []; for (i = 0; i <= 120; i++) { var x = sx[0] + (sx[1] - sx[0]) * i / 120; o.push([x, F.f(x)]); } if (p.fit === 'Line' || !p.fit) o = [o[0], o[120]]; a.curve(o, { width: 2, color: 'red' }); }
  if (/lines/.test(p.k)) draw.path(P.slice().sort(function (u, v) { return u[0] - v[0]; }).map(function (q) { return [a.X(q[0]), a.Y(q[1])]; }), { width: 1.8, color: 'blue' });
  if (!bars) P.forEach(function (q) { draw.dot(a.X(q[0]), a.Y(q[1]), 3.6, { color: 'blue' }); });
  if (F) draw.text(0, 296, F.t + ',   R^2 = ' + fmt(F.r2, 4), { size: 13, color: 'red' });
}
function table(p) {
  var R = String(p.d || '').split('\n').filter(function (l) { return l.trim(); }).slice(0, 40).map(function (l) { return (l.indexOf('\t') >= 0 ? l.split('\t') : l.split(',')).map(function (c) { return c.trim().slice(0, 60); }); }); if (!R.length) throw new Error('Type some rows first'); var n = Math.min(12, Math.max.apply(null, R.map(function (r) { return r.length; }))), W = []; for (var c = 0; c < n; c++) W.push(Math.max(44, Math.max.apply(null, R.map(function (r) { return draw.width(r[c] || '', 12); })) + 24)); var tot = W.reduce(function (s, v) { return s + v; }, 0), h = 28, H = R.length * h, x = 0;
  if (+p.head) draw.rect(0, 0, tot, h, { width: 0.5, color: 'gray', fill: '#8e8e9326' }); draw.rect(0, 0, tot, H, { width: 2 }); for (var r = 1; r < R.length; r++) draw.line(0, r * h, tot, r * h, { width: r === 1 && +p.head ? 2 : 1, color: r === 1 && +p.head ? undefined : 'gray' });
  for (c = 0; c < n; c++) { if (c) draw.line(x, 0, x, H, { width: 1, color: 'gray' }); R.forEach(function (q, i) { if (q[c]) draw.text(x + W[c] / 2, i * h + h / 2, q[c], { size: 12, align: 'center' }); }); x += W[c]; }
}
function stats(p) {
  var v = String(p.d || '').split(/[,;\s]+/).filter(Boolean).map(num); if (v.length < 2 || v.some(function (x) { return !isFinite(x); })) throw new Error('Give at least two numbers, with commas between'); var n = v.length, m = v.reduce(function (a, b) { return a + b; }, 0) / n, s = Math.sqrt(v.reduce(function (a, b) { return a + (b - m) * (b - m); }, 0) / (n - 1)), e = s / Math.sqrt(n), u = p.u ? ' ' + p.u : '';
  // Student's t, 95%, two-sided
  var tt = [0, 12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228, 2.201, 2.179, 2.16, 2.145, 2.131, 2.12, 2.11, 2.101, 2.093, 2.086, 2.08, 2.074, 2.069, 2.064, 2.06, 2.056, 2.052, 2.048, 2.045, 2.042], t = n - 1 <= 30 ? tt[n - 1] : n - 1 <= 60 ? 2.0 : 1.96;
  // the answer is rounded where its uncertainty starts
  var U = t * e, dp = U > 0 ? Math.max(0, 1 - Math.floor(Math.log10(U))) : 3; lines(0, 0, ['n = ' + n, 'Average = ' + fmt(m, 5) + u, 'Standard deviation s = ' + fmt(s) + u, 'Standard error s/√n = ' + fmt(e) + u, 'Average = ' + m.toFixed(Math.min(dp, 8)) + ' ± ' + U.toFixed(Math.min(dp, 8)) + u + '  (95%, t = ' + fmt(t, 4) + ')'], 13); draw.rect(-8, 104 - 15, draw.width('Average = ' + m.toFixed(Math.min(dp, 8)) + ' ± ' + U.toFixed(Math.min(dp, 8)) + u + '  (95%, t = ' + fmt(t, 4) + ')', 13) + 16, 30, { width: 1.8, color: 'blue' });
}
function clampN(v, a, b, d) { v = num(v); return isFinite(v) ? Math.max(a, Math.min(b, v)) : d; }
function blank(p) { var r = Math.round(clampN(p.r, 1, 40, 5)), c = Math.round(clampN(p.c, 1, 12, 4)), w = Math.min(clampN(p.w, 20, 400, 100), 720 / c), h = clampN(p.h, 14, 200, 32); draw.rect(0, 0, c * w, r * h, { width: 2 }); for (var i = 1; i < r; i++) draw.line(0, i * h, c * w, i * h, { width: i === 1 ? 2 : 1, color: i === 1 ? undefined : 'gray' }); for (i = 1; i < c; i++) draw.line(i * w, 0, i * w, r * h, { width: 1, color: 'gray' }); }
function blankAxes(p) {
  var w = 340, h = 240, s = 20, all = /four/.test(p.q), G = { width: 0.8, color: '#c7c7cc' }; if (+p.grid) { for (var x = s; x <= w; x += s) draw.line(x, 0, x, h, G); for (var y = 0; y < h; y += s) draw.line(0, y, w, y, G); } var ox = all ? 180 : 0, oy = all ? 120 : h;
  draw.arrow(all ? -12 : 0, oy, w + 16, oy, { width: 2.2 }); draw.arrow(ox, all ? h + 12 : h, ox, -16, { width: 2.2 }); for (x = s * 2; x <= w; x += s * 2) if (Math.abs(x - ox) > 1) draw.line(x, oy - 4, x, oy + 4, { width: 1.6 }); for (y = all ? 0 : h - s * 2; all ? y <= h : y >= 0; y += all ? s * 2 : -s * 2) if (Math.abs(y - oy) > 1) draw.line(ox - 4, y, ox + 4, y, { width: 1.6 }); draw.text(w + 24, oy, p.x || '', { size: 14 }); draw.text(ox, -30, p.y || '', { size: 14, align: 'center' });
}

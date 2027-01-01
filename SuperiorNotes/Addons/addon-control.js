/*addon
{"id":"control","name":"Control systems","symbol":"arrow.triangle.2.circlepath","version":1,
"about":"Block diagrams with your own transfer functions, a feedback loop with its closed form, the step response with overshoot and settling time, and a pole map.",
"buttons":[
 {"name":"Block","symbol":"auto","function":"block","place":true,"group":"Parts"},
 {"name":"Sum","symbol":"auto","function":"sum","place":true,"group":"Parts"},
 {"name":"Signal","symbol":"auto","function":"signal","place":true,"group":"Parts"},
 {"name":"Gain","symbol":"auto","function":"gain","place":true,"group":"Parts"},
 {"name":"Integrator","symbol":"auto","function":"integ","place":true,"group":"Parts"},
 {"name":"Branch point","symbol":"auto","function":"branch","place":true,"group":"Parts"},
 {"name":"Feedback loop","symbol":"auto","function":"loop","group":"Whole drawings","fields":[{"key":"c","name":"Controller","value":"K_p"},{"key":"g","name":"Plant","value":"1 / (s^2 + 2s)"},{"key":"h","name":"Sensor","value":"1","hint":"1 for a plain loop"},{"key":"d","name":"Show a disturbance","kind":"switch","value":"0"}]},
 {"name":"Step response","symbol":"auto","function":"step","group":"Whole drawings","fields":[{"key":"wn","name":"Natural frequency ω_n (rad/s)","value":"2","kind":"number"},{"key":"z","name":"Damping ratio ζ","value":"0.4","kind":"number"},{"key":"k","name":"Final value","value":"1","kind":"number"}]},
 {"name":"Pole map","symbol":"auto","function":"poles","group":"Whole drawings","fields":[{"key":"p","name":"Poles","value":"-1+2i; -1-2i; -3","hint":"like -1+2i; -3"},{"key":"z","name":"Zeros","value":"-4"}]}]}
*/
var W = { width: 2.2 }, T = { width: 1.8 };
function block(p) { draw.rect(-42, -24, 84, 48, W); if (!p.icon) { draw.arrow(-84, 0, -42, 0, T); draw.line(42, 0, 84, 0, T); draw.text(0, 0, 'G(s)', { size: 14, align: 'center' }); } }
function sumAt(x, y, a, b) { draw.circle(x, y, 14, W); draw.text(x - 24, y - 13, a, { size: 11, align: 'center' }); draw.text(x + 12, y + 24, b, { size: 11, align: 'center' }); }
function sum(p) { draw.circle(0, 0, 14, W); draw.arrow(-54, 0, -14, 0, T); draw.arrow(0, 54, 0, 14, T); draw.line(14, 0, 54, 0, T); if (!p.icon) { draw.text(-24, -13, '+', { size: 11, align: 'center' }); draw.text(13, 26, '-', { size: 11, align: 'center' }); } }
function signal(p) { draw.arrow(-42, 0, 42, 0, T); }
function gain(p) { draw.closed([[-28, -26], [-28, 26], [30, 0]], W); if (!p.icon) { draw.text(-10, 0, 'K', { size: 14, align: 'center' }); draw.arrow(-70, 0, -28, 0, T); draw.line(30, 0, 70, 0, T); } }
function integ(p) { draw.rect(-24, -28, 48, 56, W); draw.text(0, -12, '1', { size: 13, align: 'center' }); draw.line(-10, 0, 10, 0, T); draw.text(0, 12, 's', { size: 13, align: 'center' }); if (!p.icon) { draw.arrow(-66, 0, -24, 0, T); draw.line(24, 0, 66, 0, T); } }
function branch(p) { draw.line(-42, 0, 42, 0, T); draw.dot(0, 0, 4); draw.line(0, 0, 0, 42, T); }
// "1 / (s^2 + 2s)" as a real fraction
function frac(t) { t = String(t || '').trim(); var m = /^(.+?)\s*\/\s*(.+)$/.exec(t); if (!m) return [t]; var s = function (v) { v = v.trim(); return /^\(.*\)$/.test(v) && v.slice(1, -1).indexOf('(') < 0 ? v.slice(1, -1) : v; }; return [s(m[1]), s(m[2])]; }
function tf(x, y, t) { var f = frac(t), w = Math.max.apply(null, f.map(function (v) { return draw.width(v, 12); })) + 24; w = Math.max(64, w); draw.rect(x, y - 26, w, 52, W); if (f.length === 1) draw.text(x + w / 2, y, f[0], { size: 14, align: 'center' }); else { draw.text(x + w / 2, y - 12, f[0], { size: 12, align: 'center' }); draw.line(x + 8, y, x + w - 8, y, { width: 1.3 }); draw.text(x + w / 2, y + 12, f[1], { size: 12, align: 'center' }); } return w; }
function loop(p) {
  var one = String(p.h).trim() === '1' || !String(p.h || '').trim(), x = 0; draw.text(-6, -16, 'R(s)', { size: 12 }); draw.arrow(-10, 0, 50, 0, T); sumAt(64, 0, '+', '-'); x = 78; draw.arrow(x, 0, x + 52, 0, T); draw.text(x + 24, -13, 'E(s)', { size: 11, align: 'center' }); x += 52;
  x += tf(x, 0, p.c || 'C'); draw.arrow(x, 0, x + 44, 0, T); x += 44;
  if (+p.d) { draw.circle(x + 14, 0, 14, W); draw.arrow(x + 14, -62, x + 14, -14, T); draw.text(x + 22, -54, 'D(s)', { size: 12 }); draw.text(x - 7, -12, '+', { size: 11, align: 'center' }); draw.text(x + 25, -22, '+', { size: 11, align: 'center' }); x += 28; draw.arrow(x, 0, x + 36, 0, T); x += 36; }
  x += tf(x, 0, p.g || 'G'); var b = x + 34; draw.arrow(x, 0, x + 88, 0, T); draw.text(x + 94, 0, 'Y(s)', { size: 12 }); draw.dot(b, 0, 4);
  var y = 82, m = (64 + b) / 2; if (one) { draw.path([[b, 0], [b, y], [64, y], [64, 30]], T); draw.arrow(64, 40, 64, 14, T); } else { var from = __ops.length, w = tf(0, y, p.h), d = m - w / 2; __ops.slice(from).forEach(function (o) { if (o.points) o.points = o.points.map(function (q) { return [q[0] + d, q[1]]; }); else o.x += d; }); draw.path([[b, 0], [b, y], [d + w + 6, y]], T); draw.arrow(d + w + 24, y, d + w, y, T); draw.path([[d, y], [64, y], [64, 30]], T); draw.arrow(64, 40, 64, 14, T); }
  draw.text(0, y + 54, one ? 'Y/R = C G / (1 + C G)' : 'Y/R = C G / (1 + C G H)', { size: 13 }); draw.text(0, y + 80, 'with C = ' + (p.c || 'C') + ',  G = ' + (p.g || 'G') + (one ? '' : ',  H = ' + p.h), { size: 12 });
}
function step(p) {
  var w = need(p.wn, 'The natural frequency'), z = need(p.z, 'The damping ratio'), K = need(p.k, 'The final value'); if (w <= 0 || z < 0 || K === 0) throw new Error('ω_n has to be more than 0, and ζ can\'t be negative'); if (z > 20 || w > 1e6) throw new Error('That\'s too big to draw');
  var wd = w * Math.sqrt(Math.abs(1 - z * z)), f; if (Math.abs(z - 1) < 1e-6) f = function (t) { return 1 - (1 + w * t) * Math.exp(-w * t); }; else if (z < 1) f = function (t) { return 1 - Math.exp(-z * w * t) * (Math.cos(wd * t) + z * w / wd * Math.sin(wd * t)); }; else { var a1 = z * w - wd, a2 = z * w + wd; f = function (t) { return 1 - (a2 * Math.exp(-a1 * t) - a1 * Math.exp(-a2 * t)) / (a2 - a1); }; }
  var Ts = z > 0 ? 4 / (z * w) : Infinity, Tx = z > 1 ? 6 / (z * w - wd) : Math.min(8 * 2 * Math.PI / w, z > 0.01 ? 1.5 * Ts : 1e9), q = [], os = z < 1 ? Math.exp(-Math.PI * z / Math.sqrt(1 - z * z)) : 0; for (var i = 0; i <= 360; i++) { var t = Tx * i / 360; q.push([t, K * f(t)]); }
  // settling, read off the curve: the last time it's more than 2% away
  var last = 0; if (z > 0) for (var j = 0; j <= 20000; j++) { var u = Math.max(Tx, Ts * 2) * j / 20000; if (Math.abs(f(u) - 1) > 0.02) last = u; }
  var hi = K * Math.max(1.15, (1 + os) * 1.12), a = axes({ w: 380, h: 210, xmin: 0, xmax: Tx, ymin: Math.min(0, hi), ymax: Math.max(0, hi), xlabel: 't (s)', ylabel: 'y(t)' });
  draw.line(a.X(0), a.Y(K), a.X(Tx), a.Y(K), { width: 1.2, dash: 'dash', color: 'gray' }); if (z > 0) [0.98, 1.02].forEach(function (b) { draw.line(a.X(0), a.Y(K * b), a.X(Tx), a.Y(K * b), { width: 0.8, dash: 'dot', color: 'gray' }); });
  a.curve(q, { width: 2.4, color: 'blue' }); var out = [];
  if (z < 1) { var tp = Math.PI / wd; draw.dot(a.X(tp), a.Y(K * (1 + os)), 4, { color: 'red' }); draw.text(a.X(tp) + 8, a.Y(K * (1 + os)) - 9, 'peak ' + fmt(K * (1 + os)), { size: 11, color: 'red' }); out.push('Peak time t_p = π / ω_d = ' + fmt(tp) + ' s'); out.push('Overshoot = ' + fmt(os * 100) + ' %'); }
  if (z > 0) { if (last < Tx) draw.line(a.X(last), a.Y(0), a.X(last), a.Y(K), { width: 1.2, dash: 'dash', color: 'red' }); out.push('Settles (2%) at ' + fmt(last) + ' s' + (z < 1 ? ',  4/(ζ ω_n) = ' + fmt(Ts) + ' s' : '')); } else out.push('No damping: it never settles');
  out.unshift('ω_n = ' + fmt(w) + ' rad/s,  ζ = ' + fmt(z) + (z < 1 && z > 0 ? ' (underdamped)' : z === 1 ? ' (critically damped)' : z > 1 ? ' (overdamped)' : '')); lines(0, 248, out, 12, 24);
}
function roots(t) { return String(t || '').split(/;|\n|,/).map(function (s) { s = s.replace(/\s/g, '').replace(/j/g, 'i').replace(/−/g, '-'); if (!s) return null; var m = /^([-+]?[\d.]+)?(?:([-+]?)([\d.]*)i)?$/.exec(s); if (!m || (m[1] === undefined && s.indexOf('i') < 0)) throw new Error('Can\'t read “' + s + '”. Write it like -1+2i'); var im = s.indexOf('i') < 0 ? 0 : (m[2] === '-' ? -1 : 1) * (m[3] === '' ? 1 : +m[3]), re = m[1] === undefined ? 0 : +m[1]; if (s.indexOf('i') >= 0 && m[2] === '' && m[3] === '') { im = re; re = 0; } return [re, im]; }).filter(Boolean); }
function poles(p) {
  var P = roots(p.p), Z = roots(p.z); if (!P.length) throw new Error('Give at least one pole, like -1+2i'); var all = P.concat(Z), m = Math.max(1, Math.max.apply(null, all.map(function (q) { return Math.max(Math.abs(q[0]), Math.abs(q[1])); }))) * 1.25, a = axes({ w: 300, h: 270, xmin: -m, xmax: m * 0.6, ymin: -m * 0.72, ymax: m * 0.72 > 0 ? m * 0.72 : 1, xlabel: 'Re', ylabel: 'Im' });
  m = 0; draw.path([[a.X(a.x0), a.y], [a.X(0), a.y], [a.X(0), a.y + a.h], [a.X(a.x0), a.y + a.h], [a.X(a.x0), a.y]], { width: 0.5, color: 'green', fill: '#30a46c1a' });
  P.forEach(function (q) { var x = a.X(q[0]), y = a.Y(Math.max(a.y0, Math.min(a.y1, q[1]))); draw.line(x - 6, y - 6, x + 6, y + 6, { width: 2.4, color: 'red' }); draw.line(x - 6, y + 6, x + 6, y - 6, { width: 2.4, color: 'red' }); }); Z.forEach(function (q) { draw.circle(a.X(q[0]), a.Y(Math.max(a.y0, Math.min(a.y1, q[1]))), 6, { width: 2.2, color: 'blue' }); });
  var worst = Math.max.apply(null, P.map(function (q) { return q[0]; })), t = worst < -1e-9 ? 'Stable: every pole is on the left' : worst > 1e-9 ? 'Unstable: a pole is on the right' : 'On the edge: a pole sits on the axis'; draw.text(0, 296, t, { size: 13 });
  var c = P.filter(function (q) { return q[1] > 1e-9; })[0]; if (c) { var wn = Math.hypot(c[0], c[1]); draw.text(0, 320, 'Pair: ω_n = ' + fmt(wn) + ' rad/s,  ζ = ' + fmt(-c[0] / wn), { size: 12 }); }
}

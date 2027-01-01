/*addon
{"id":"mechanics","name":"Statics","symbol":"scalemass","version":2,
"about":"Free body diagrams: forces you aim by dragging, moments, supports and loads, plus whole problems (a block on a slope, two cables, pulleys, a projectile) drawn with their numbers.",
"options":[{"key":"width","name":"Line width","min":1,"max":5,"value":2.2},{"key":"g","name":"Gravity (9.81 m/s², or 32.2 ft/s²)","min":1,"max":35,"value":9.81}],
"buttons":[
 {"name":"Force","symbol":"auto","function":"force","place":true,"group":"Forces","hint":"Drag to aim it"},
 {"name":"Weight","symbol":"auto","function":"weight","place":true,"group":"Forces"},
 {"name":"Moment ↺","symbol":"auto","function":"moment","place":true,"group":"Forces"},
 {"name":"Moment ↻","symbol":"auto","function":"momentCW","place":true,"group":"Forces"},
 {"name":"Even load","symbol":"auto","function":"load","place":true,"group":"Forces"},
 {"name":"Ramp load","symbol":"auto","function":"ramp","place":true,"group":"Forces"},
 {"name":"Force at an angle","symbol":"angle","function":"angled","group":"Forces","fields":[
  {"key":"name","name":"Name","value":"F"},{"key":"f","name":"Size","value":"50","kind":"number"},{"key":"unit","name":"Unit","kind":"choice","choices":["N","kN","lb"],"value":"N"},
  {"key":"ang","name":"Angle from the x axis (degrees)","value":"30","kind":"number"},{"key":"parts","name":"Show x and y parts","kind":"switch","value":"1"}]},
 {"name":"Pin","symbol":"auto","function":"pin","place":true,"group":"Supports and bodies"},
 {"name":"Roller","symbol":"auto","function":"roller","place":true,"group":"Supports and bodies"},
 {"name":"Fixed","symbol":"auto","function":"fixed","place":true,"group":"Supports and bodies"},
 {"name":"Beam","symbol":"auto","function":"beam","place":true,"group":"Supports and bodies"},
 {"name":"Block","symbol":"auto","function":"block","place":true,"group":"Supports and bodies"},
 {"name":"Spring","symbol":"auto","function":"spring","place":true,"group":"Supports and bodies"},
 {"name":"Damper","symbol":"auto","function":"damper","place":true,"group":"Supports and bodies"},
 {"name":"Pulley","symbol":"auto","function":"pulley","place":true,"group":"Supports and bodies"},
 {"name":"Ground","symbol":"auto","function":"floor","place":true,"group":"Supports and bodies"},
 {"name":"Center of mass","symbol":"auto","function":"com","place":true,"group":"Supports and bodies"},
 {"name":"x y axes","symbol":"auto","function":"axes2","place":true,"group":"Axes and sizes"},
 {"name":"x y z axes","symbol":"auto","function":"axes3","place":true,"group":"Axes and sizes"},
 {"name":"Dimension","symbol":"auto","function":"dimension","place":true,"group":"Axes and sizes"},
 {"name":"Block on a slope","symbol":"auto","function":"slope","group":"Whole problems","fields":[
  {"key":"m","name":"Mass (kg)","value":"10","kind":"number"},{"key":"ang","name":"Slope (degrees)","value":"25","kind":"number"},{"key":"mu","name":"Static friction μ_s","value":"0.4","kind":"number"},{"key":"work","name":"Write out the answer","kind":"switch","value":"1"}]},
 {"name":"Weight on two cables","symbol":"auto","function":"cables","group":"Whole problems","fields":[
  {"key":"w","name":"Weight (N)","value":"100","kind":"number"},{"key":"a","name":"Left cable, above level (degrees)","value":"30","kind":"number"},{"key":"b","name":"Right cable, above level (degrees)","value":"45","kind":"number"}]},
 {"name":"Two masses on a pulley","symbol":"auto","function":"atwood","group":"Whole problems","fields":[
  {"key":"a","name":"Left mass (kg)","value":"3","kind":"number"},{"key":"b","name":"Right mass (kg)","value":"5","kind":"number"}]},
 {"name":"Projectile","symbol":"auto","function":"projectile","group":"Whole problems","fields":[
  {"key":"v","name":"Launch speed (m/s)","value":"20","kind":"number"},{"key":"ang","name":"Angle (degrees)","value":"45","kind":"number"},{"key":"h","name":"Starting height (m)","value":"0","kind":"number"}]}],
"tools":[{"name":"place_part","about":"Place a statics part with its middle at x,y, turned by rotate degrees.","params":{"part":"force, weight, moment, momentcw, load, ramp, pin, roller, fixed, beam, block, spring, damper, pulley, floor, com, axes, axes3, dimension","x":"x","y":"y","rotate":"Degrees"}}]}
*/
function W() { return { width: +app.option('width') || 2.2 }; }
function G() { return +app.option('g') || 9.81; }
function name(p, x, y, t) { if (!p.icon) draw.label(x, y, t, { size: 14 }); }
function rad(d) { return d * Math.PI / 180; }

function force(p) { draw.arrow(-48, 0, 48, 0, W()); name(p, 0, -15, 'F'); }
function weight(p) { draw.arrow(0, -40, 0, 40, W()); name(p, 12, 10, 'W'); }
function moment(p) { draw.turn(0, 0, 30, 50, -260, W()); draw.dot(0, 0, 2.5); name(p, 42, -20, 'M'); }
function momentCW(p) { draw.turn(0, 0, 30, 130, 260, W()); draw.dot(0, 0, 2.5); name(p, 42, -20, 'M'); }
function load(p) { draw.line(-90, -42, 90, -42, W()); for (var i = 0; i <= 8; i++) draw.arrow(-90 + i * 22.5, -42, -90 + i * 22.5, 0, { width: 1.5, head: 8 }); name(p, 0, -56, 'w'); }
function ramp(p) { draw.line(-90, 0, 90, -50, W()); draw.line(90, -50, 90, 0, { width: 1.5 }); for (var i = 2; i <= 8; i++) draw.arrow(-90 + i * 22.5, -50 * i / 8, -90 + i * 22.5, 0, { width: 1.5, head: Math.min(8, i * 2.2) }); name(p, 104, -50, 'w_0'); }
function pinAt(x, y) { draw.closed([[x, y], [x - 20, y + 32], [x + 20, y + 32]], W()); draw.line(x - 30, y + 32, x + 30, y + 32, W()); draw.hatch(x - 30, y + 32, x + 30, y + 32, 1); draw.circle(x, y, 4, { width: 1.8, fill: '#ffffff' }); }
function rollerAt(x, y) { draw.closed([[x, y], [x - 18, y + 24], [x + 18, y + 24]], W()); draw.circle(x - 10, y + 30, 5.5, { width: 1.8 }); draw.circle(x + 10, y + 30, 5.5, { width: 1.8 }); draw.line(x - 30, y + 36.5, x + 30, y + 36.5, W()); draw.hatch(x - 30, y + 36.5, x + 30, y + 36.5, 1); draw.circle(x, y, 4, { width: 1.8, fill: '#ffffff' }); }
function pin() { pinAt(0, -16); }
function roller() { rollerAt(0, -18); }
function fixed() { draw.line(0, -48, 0, 48, W()); draw.hatch(0, -48, 0, 48, 1); }
function beam() { draw.rect(-150, -8, 300, 16, W()); }
function block(p) { draw.rect(-34, -26, 68, 52, W()); if (!p.icon) draw.text(0, 0, 'm', { size: 14, align: 'center' }); }
function springPts(x0, x1, y, n, a) { var o = [[x0, y], [x0 + 14, y]], L = x1 - x0 - 28; for (var k = 0; k < n; k++) o.push([x0 + 14 + L * (k + 0.5) / n, y + (k % 2 ? a : -a)]); o.push([x1 - 14, y]); o.push([x1, y]); return o; }
function spring(p) { draw.path(springPts(-60, 60, 0, 8, 11), W()); name(p, 0, -24, 'k'); }
function damper(p) { draw.line(-60, 0, -18, 0, W()); draw.path([[22, -14], [-18, -14], [-18, 14], [22, 14]], W()); draw.line(8, -10, 8, 10, W()); draw.line(8, 0, 60, 0, W()); name(p, 0, -28, 'c'); }
function pulley() { draw.circle(0, 0, 28, W()); draw.dot(0, 0, 3.5); draw.line(0, 0, 0, -56, W()); draw.line(-28, 0, -28, 76, W()); draw.line(28, 0, 28, 76, W()); }
function floor() { draw.line(-80, 0, 80, 0, W()); draw.hatch(-80, 0, 80, 0, 1); }
function com(p) { var r = 11; draw.circle(0, 0, r, W()); [[180, 270], [0, 90]].forEach(function (q) { draw.closed([[0, 0]].concat(draw.arcPts(0, 0, r, r, q[0], q[1])), { width: 1, fill: p.ink || 'black' }); }); name(p, 20, 0, 'G'); }
function axes2(p) { draw.arrow(-30, 30, 42, 30, W()); draw.arrow(-30, 30, -30, -42, W()); if (!p.icon) { draw.text(50, 30, 'x', { size: 13 }); draw.text(-30, -54, 'y', { size: 13, align: 'center' }); } }
function axes3(p) { draw.arrow(0, 10, 58, 10, W()); draw.arrow(0, 10, 0, -52, W()); draw.arrow(0, 10, -36, 46, W()); if (!p.icon) { draw.text(66, 10, 'y', { size: 13 }); draw.text(0, -64, 'z', { size: 13, align: 'center' }); draw.text(-44, 54, 'x', { size: 13, align: 'center' }); } }
function dimension(p) { draw.dim(-90, 0, 90, 0, null, { width: 1.5 }); name(p, 0, -14, 'L'); }

function angled(p) {
  var a = need(p.ang, 'The angle'), F = need(p.f, 'The size'), L = 110, x = L * Math.cos(rad(a)), y = -L * Math.sin(rad(a)), n = p.name || 'F', on = +p.parts;
  draw.arrow(0, 0, x, y, { width: 2.6 }); draw.line(0, 0, x >= 0 ? 75 : -75, 0, { width: 1.2, dash: 'dash', color: 'gray' });
  var base = x >= 0 ? 0 : 180, to = -a; while (to - base > 180) to -= 360; while (to - base < -180) to += 360;
  if (Math.abs(to - base) > 4) { draw.arc(0, 0, 36, base, to, { width: 1.3 }); var m = rad((base + to) / 2); draw.text(54 * Math.cos(m), 54 * Math.sin(m), fmt(Math.abs(to - base)) + '°', { size: 11, align: 'center' }); }
  draw.text(x + (x >= 0 ? 8 : -8), y + (y <= 0 ? -10 : 10), n + ' = ' + fmt(F) + ' ' + p.unit, { size: 14, align: x >= 0 ? 'left' : 'right' });
  if (on) {
    var C = { width: 1.8, color: 'blue', head: 10 };
    if (Math.abs(x) > 12) draw.arrow(0, 0, x, 0, C); if (Math.abs(y) > 12) draw.arrow(x, 0, x, y, C);
    var b = Math.max(0, y) + 26;
    draw.text(-10, b, n + '_x = ' + fmt(F) + ' cos ' + fmt(a) + '° = ' + fmt(F * Math.cos(rad(a))) + ' ' + p.unit, { size: 12, color: 'blue' });
    draw.text(-10, b + 24, n + '_y = ' + fmt(F) + ' sin ' + fmt(a) + '° = ' + fmt(F * Math.sin(rad(a))) + ' ' + p.unit, { size: 12, color: 'blue' });
  }
}
function slope(p) {
  var m = need(p.m, 'The mass'), t = need(p.ang, 'The slope'), mu = need(p.mu, 'Friction'); if (t <= 0 || t >= 80) throw new Error('The slope has to be between 0 and 80 degrees');
  var w = Math.min(300, 190 / Math.tan(rad(t))), h = w * Math.tan(rad(t)), a = rad(t), cx = w * 0.52, cy = -cx * Math.tan(a), ux = Math.cos(a), uy = -Math.sin(a), nx = -Math.sin(a), ny = -Math.cos(a);
  draw.closed([[0, 0], [w, 0], [w, -h]], W()); draw.arc(0, 0, 44, 0, -t, { width: 1.3 }); draw.text(54 * Math.cos(a / 2), -54 * Math.sin(a / 2), fmt(t) + '°', { size: 11 });
  function at(u, v) { return [cx + ux * u + nx * v, cy + uy * u + ny * v]; }
  draw.closed([at(-26, 0), at(26, 0), at(26, 38), at(-26, 38)], W());
  var c = at(0, 19), N = at(0, 104), f = at(88, 0), q = { width: 2.2, color: 'blue' }; draw.dot(c[0], c[1], 3);
  draw.arrow(c[0], c[1], c[0], c[1] + 84, q); draw.text(c[0] + 9, c[1] + 74, 'W = mg', { size: 12, color: 'blue' });
  var n0 = at(0, 38); draw.arrow(n0[0], n0[1], N[0], N[1], q); draw.text(N[0] - 8, N[1] - 4, 'N', { size: 13, color: 'blue', align: 'right' });
  var f0 = at(26, 3), f1 = at(84, 3); draw.arrow(f0[0], f0[1], f1[0], f1[1], q); draw.text(f1[0] - 8, f1[1] - 16, 'F_f', { size: 13, color: 'blue', align: 'right' });
  if (+p.work) {
    var wt = m * G(), n = wt * Math.cos(a), dn = wt * Math.sin(a), mx = mu * n, hold = dn <= mx;
    lines(0, 34, ['W = mg = ' + fmt(m) + ' · ' + fmt(G()) + ' = ' + fmt(wt) + ' N', 'N = W cos θ = ' + fmt(n) + ' N', 'Needed to hold: W sin θ = ' + fmt(dn) + ' N', 'Most friction can give: μ_s N = ' + fmt(mx) + ' N', hold ? 'It holds, F_f = ' + fmt(dn) + ' N' : 'It slides, since ' + fmt(dn) + ' > ' + fmt(mx)], 12);
  }
}
function cables(p) {
  var w = need(p.w, 'The weight'), a = need(p.a, 'The left angle'), b = need(p.b, 'The right angle'); if (a <= 0 || b <= 0 || a >= 90 || b >= 90) throw new Error('Both angles have to be between 0 and 90 degrees');
  var h = 90, xa = -Math.min(190, h / Math.tan(rad(a))), xb = Math.min(190, h / Math.tan(rad(b))), ya = xa * Math.tan(rad(a)), yb = -xb * Math.tan(rad(b)), top = Math.min(ya, yb);
  draw.line(xa - 24, ya, xa + 24, ya, W()); draw.hatch(xa - 24, ya, xa + 24, ya, -1); draw.line(xb - 24, yb, xb + 24, yb, W()); draw.hatch(xb - 24, yb, xb + 24, yb, -1);
  draw.line(0, 0, xa, ya, W()); draw.line(0, 0, xb, yb, W()); draw.dot(0, 0, 3.5); draw.line(-62, 0, 62, 0, { width: 1.1, dash: 'dash', color: 'gray' });
  draw.arc(0, 0, 40, 180, 180 + a, { width: 1.2 }); draw.arc(0, 0, 40, 0, -b, { width: 1.2 }); draw.text(-54, -54 * Math.sin(rad(a / 2)), fmt(a) + '°', { size: 11, align: 'right' }); draw.text(54, -54 * Math.sin(rad(b / 2)), fmt(b) + '°', { size: 11 });
  draw.text(xa * 0.5 + 8, ya * 0.5 - 15, 'T_1', { size: 14, color: 'blue' }); draw.text(xb * 0.5 - 8, yb * 0.5 - 15, 'T_2', { size: 14, align: 'right', color: 'blue' });
  draw.line(0, 0, 0, 30, W()); draw.rect(-28, 30, 56, 36, W()); draw.text(0, 48, fmt(w) + ' N', { size: 11, align: 'center' });
  var s = Math.sin(rad(a + b)), t1 = w * Math.cos(rad(b)) / s, t2 = w * Math.cos(rad(a)) / s;
  lines(Math.min(xa, -90), 94, ['ΣF_x = 0: T_1 cos ' + fmt(a) + '° = T_2 cos ' + fmt(b) + '°', 'ΣF_y = 0: T_1 sin ' + fmt(a) + '° + T_2 sin ' + fmt(b) + '° = ' + fmt(w) + ' N', 'T_1 = ' + fmt(t1) + ' N,  T_2 = ' + fmt(t2) + ' N'], 12);
}
function atwood(p) {
  var a = need(p.a, 'The left mass'), b = need(p.b, 'The right mass'), g = G(), acc = (b - a) * g / (a + b), T = 2 * a * b * g / (a + b), la = a >= b ? 110 : 70, lb = a >= b ? 70 : 110;
  draw.line(-50, -70, 50, -70, W()); draw.hatch(-50, -70, 50, -70, -1); draw.line(0, -70, 0, 0, W()); draw.circle(0, 0, 30, W()); draw.dot(0, 0, 3.5);
  [[-30, la, a, 'm_1'], [30, lb, b, 'm_2']].forEach(function (q) { var s = q[0] < 0 ? -1 : 1; draw.line(q[0], 0, q[0], q[1], W()); draw.rect(q[0] + (s < 0 ? -38 : -18), q[1], 56, 40, W()); draw.text(q[0] + (s < 0 ? -10 : 10), q[1] + 20, fmt(q[2]) + ' kg', { size: 11, align: 'center' }); var down = (s < 0) === (acc < 0); if (Math.abs(acc) > 1e-9) { var x = q[0] + s * 56, y = q[1] + 20; draw.arrow(x, y + (down ? -20 : 20), x, y + (down ? 20 : -20), { width: 1.8, color: 'blue' }); draw.text(x + s * 8, y, 'a', { size: 13, color: 'blue', align: s < 0 ? 'right' : 'left' }); } });
  draw.text(-38, 36, 'T', { size: 13, align: 'right', color: 'blue' }); draw.text(38, 36, 'T', { size: 13, color: 'blue' });
  lines(-110, 180, ['a = (m_2 - m_1) g / (m_1 + m_2) = ' + fmt(Math.abs(acc)) + ' m/s^2' + (acc < 0 ? ' (left side down)' : acc > 0 ? ' (right side down)' : ''), 'T = 2 m_1 m_2 g / (m_1 + m_2) = ' + fmt(T) + ' N'], 12);
}
function projectile(p) {
  var v = need(p.v, 'The speed'), t = rad(need(p.ang, 'The angle')), h = need(p.h, 'The height'), g = G(), vx = v * Math.cos(t), vy = v * Math.sin(t), T = (vy + Math.sqrt(vy * vy + 2 * g * h)) / g, R = vx * T, H = h + (vy > 0 ? vy * vy / (2 * g) : 0);
  if (!(T > 0) || vx < 1e-6) throw new Error('That throw never lands anywhere: try an angle below 90');
  var k = Math.min(340 / R, 190 / H), q = []; for (var i = 0; i <= 48; i++) { var s = T * i / 48; q.push([vx * s * k, -(h + vy * s - g * s * s / 2) * k]); }
  draw.line(-20, 0, Math.max(R * k + 40, 120), 0, W()); draw.hatch(-20, 0, Math.max(R * k + 40, 120), 0, 1); draw.path(q, { width: 2.2, dash: 'dash', color: 'blue' }); draw.dot(0, -h * k, 5);
  draw.arrow(0, -h * k, 62 * Math.cos(t), -h * k - 62 * Math.sin(t), W()); draw.text(62 * Math.cos(t) - 8, -h * k - 62 * Math.sin(t) - 12, 'v_0 = ' + fmt(v) + ' m/s', { size: 12, align: 'right' });
  if (vy > 0) { var xa = vx * vy / g * k; draw.line(xa, 0, xa, -H * k, { width: 1.2, dash: 'dash', color: 'gray' }); draw.text(xa + 6, -H * k / 2, 'H', { size: 12 }); }
  draw.dim(0, 34, R * k, 34, 'R', { width: 1.3 });
  lines(-10, 64, ['Time in the air: t = ' + fmt(T) + ' s', 'Range: R = v_0 cos θ · t = ' + fmt(R) + ' m', 'Highest point: H = ' + fmt(H) + ' m'], 12);
}
function place_part(a) {
  var f = { force: force, weight: weight, moment: moment, momentcw: momentCW, load: load, ramp: ramp, pin: pin, roller: roller, fixed: fixed, beam: beam, block: block, spring: spring, damper: damper, pulley: pulley, floor: floor, com: com, axes: axes2, axes3: axes3, dimension: dimension }[String(a.part || '').toLowerCase()];
  if (!f) throw new Error('Unknown part “' + a.part + '”.'); f(a); return 'Placed ' + a.part + ', its middle at the spot you gave.';
}

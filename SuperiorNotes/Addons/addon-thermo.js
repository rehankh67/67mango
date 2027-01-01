/*addon
{"id":"thermo","name":"Thermo and fluids","symbol":"auto:turbine","version":1,
"about":"Devices, system boundaries, heat and work arrows, and whole cycles with numbered states. Also P–v and T–s axes, a pipe that solves Bernoulli, and the ideal gas law.",
"buttons":[
 {"name":"System boundary","symbol":"auto","function":"boundary","place":true,"group":"System"},
 {"name":"Heat in","symbol":"auto","function":"heat","place":true,"group":"System"},
 {"name":"Work out","symbol":"auto","function":"work","place":true,"group":"System"},
 {"name":"Mass flow","symbol":"auto","function":"flow","place":true,"group":"System"},
 {"name":"State number","symbol":"auto","function":"state","place":true,"group":"System"},
 {"name":"Turbine","symbol":"auto","function":"turbine","place":true,"group":"Devices"},
 {"name":"Compressor","symbol":"auto","function":"compressor","place":true,"group":"Devices"},
 {"name":"Pump","symbol":"auto","function":"pump","place":true,"group":"Devices"},
 {"name":"Nozzle","symbol":"auto","function":"nozzle","place":true,"group":"Devices"},
 {"name":"Diffuser","symbol":"auto","function":"diffuser","place":true,"group":"Devices"},
 {"name":"Throttle valve","symbol":"auto","function":"valve","place":true,"group":"Devices"},
 {"name":"Heat exchanger","symbol":"auto","function":"hx","place":true,"group":"Devices"},
 {"name":"Mixing tee","symbol":"auto","function":"mixer","place":true,"group":"Devices"},
 {"name":"Piston","symbol":"auto","function":"piston","place":true,"group":"Devices"},
 {"name":"Tank","symbol":"auto","function":"tank","place":true,"group":"Devices"},
 {"name":"Cycle","symbol":"auto","function":"cycle","group":"Whole drawings","fields":[{"key":"k","name":"Cycle","kind":"choice","choices":["Rankine","Refrigeration","Brayton"],"value":"Rankine"}]},
 {"name":"Property diagram","symbol":"auto","function":"diagram","group":"Whole drawings","fields":[{"key":"k","name":"Axes","kind":"choice","choices":["P–v with dome","T–v with dome","T–s with dome"],"value":"P–v with dome"}]},
 {"name":"Pipe (Bernoulli)","symbol":"auto","function":"pipe","group":"Whole drawings","fields":[
  {"key":"d1","name":"Diameter 1 (cm)","value":"10","kind":"number"},{"key":"d2","name":"Diameter 2 (cm)","value":"5","kind":"number"},{"key":"v","name":"Speed at 1 (m/s)","value":"2","kind":"number"},{"key":"p","name":"Pressure at 1 (kPa)","value":"200","kind":"number"},{"key":"z","name":"Height of 2 above 1 (m)","value":"0","kind":"number"},{"key":"r","name":"Density (kg/m³)","value":"1000","kind":"number"}]},
 {"name":"Ideal gas","symbol":"bubbles.and.sparkles","function":"gas","group":"Whole drawings","fields":[
  {"key":"g","name":"Gas","kind":"choice","choices":["Air","N₂","O₂","CO₂","Helium","Steam"],"value":"Air"},{"key":"P","name":"Pressure (kPa)","value":"100"},{"key":"V","name":"Volume (m³)","value":"1"},{"key":"m","name":"Mass (kg)","value":"","hint":"leave out the one to find"},{"key":"T","name":"Temperature (°C)","value":"25"}]}],
"tools":[{"name":"place_part","about":"Place a thermodynamics device with its middle at x,y, turned by rotate degrees.","params":{"part":"turbine, compressor, pump, nozzle, diffuser, valve, hx, mixer, piston, tank, boundary, heat, work, flow","x":"x","y":"y","rotate":"Degrees"}}]}
*/
var W = { width: 2.2 }, T = { width: 1.6 };
function nm(p, x, y, t, c) { if (!p.icon) draw.label(x, y, t, { size: 13, color: c }); }
function boundary() { draw.closed([[-90, -60], [90, -60], [90, 60], [-90, 60]], { width: 1.8, dash: 'dash', color: 'red' }); }
function heat(p) { var q = [[-44, 0]]; for (var i = 0; i <= 30; i++) q.push([-38 + i * 2, 7 * Math.sin(i / 30 * 6 * Math.PI)]); draw.path(q, { width: 2.2, color: 'red' }); draw.arrow(22, 0, 44, 0, { width: 2.2, color: 'red' }); nm(p, 0, -20, 'Q', 'red'); }
function work(p) { draw.arrow(-44, 0, 44, 0, { width: 2.8, color: 'blue', head: 14 }); nm(p, 0, -16, 'W', 'blue'); }
function flow(p) { draw.arrow(-44, 0, 44, 0, W); if (!p.icon) { nm(p, 0, -15, 'm'); draw.dot(0, -25, 1.6); } }
function state(p) { var k = 's:' + p.key, n = (+app.storage(k) || 0) + 1; if (!p.icon && !p.preview) app.storage(k, n); draw.circle(0, 0, 11, { width: 1.8 }); draw.text(0, 0, p.icon ? '1' : String(n), { size: 12, align: 'center' }); }
function trap(x, y, a, b, w, s) { draw.closed([[x - w, y - a], [x + w, y - b], [x + w, y + b], [x - w, y + a]], s || W); }
function io(x0, x1) { draw.arrow(-x0 - 40, 0, -x0, 0, T); draw.arrow(x1, 0, x1 + 40, 0, T); }
function turbine(p) { trap(0, 0, 18, 40, 30); if (!p.icon) { draw.arrow(-30, -50, -30, -18, T); draw.arrow(30, 40, 30, 72, T); draw.arrow(30, 0, 66, 0, { width: 2.2, color: 'blue' }); nm(p, 78, -1, 'W_t', 'blue'); } }
function compressor(p) { trap(0, 0, 40, 18, 30); if (!p.icon) { draw.arrow(-30, 72, -30, 40, T); draw.arrow(30, -18, 30, -50, T); draw.arrow(-66, 0, -30, 0, { width: 2.2, color: 'blue' }); nm(p, -78, -1, 'W_c', 'blue'); } }
function pump(p) { draw.circle(0, 0, 24, W); draw.closed([[-12, -21], [-12, 21], [24, 0]], T); if (!p.icon) { io(24, 24); draw.arrow(0, 60, 0, 25, { width: 2.2, color: 'blue' }); nm(p, 12, 48, 'W_p', 'blue'); } }
function nozzle(p) { draw.path([[-45, -30], [45, -12]], W); draw.path([[-45, 30], [45, 12]], W); if (!p.icon) { io(48, 48); } }
function diffuser(p) { draw.path([[-45, -12], [45, -30]], W); draw.path([[-45, 12], [45, 30]], W); if (!p.icon) { io(48, 48); } }
function valve(p) { draw.closed([[-20, -14], [-20, 14], [20, -14], [20, 14]], W); draw.line(0, 0, 0, -20, W); draw.line(-11, -20, 11, -20, W); if (!p.icon) io(20, 20); }
function zigz(x0, x1, y, a) { var q = [[x0, y]], n = 6, L = (x1 - x0) / n; for (var i = 0; i < n; i++) q.push([x0 + (i + 0.5) * L, y + (i % 2 ? a : -a)]); q.push([x1, y]); return q; }
function hx(p) { draw.rect(-52, -26, 104, 52, W); draw.path([[-92, 0]].concat(zigz(-44, 44, 0, 13)).concat([[92, 0]]), W); if (!p.icon) { draw.arrow(70, 0, 94, 0, T); draw.arrow(30, -58, 30, -26, T); draw.arrow(-30, 26, -30, 58, T); } }
function mixer(p) { draw.rect(-28, -28, 56, 56, W); draw.arrow(-70, -14, -28, -14, T); draw.arrow(-70, 14, -28, 14, T); draw.arrow(28, 0, 70, 0, T); }
function piston(p) { draw.path([[-34, -60], [-34, 50], [34, 50], [34, -60]], W); draw.rect(-32, -14, 64, 14, { width: 1.8, fill: '#d1d1d6' }); draw.line(0, -14, 0, -70, { width: 3 }); if (!p.icon) nm(p, 0, 24, 'Gas'); }
function tank(p) { draw.path([[-34, -36]].concat(draw.arcPts(0, -36, 34, 14, 180, 360)).concat([[34, 36]]).concat(draw.arcPts(0, 36, 34, 14, 0, 180)).concat([[-34, -36]]), W); }
function cycle(p) {
  var k = p.k || 'Rankine', B = { width: 2.2, color: 'blue' }, R = { width: 2.2, color: 'red' };
  function num1(x, y, n) { draw.circle(x, y, 10, { width: 1.5 }); draw.text(x, y, String(n), { size: 11, align: 'center' }); }
  function box(x, y, w, h, t) { draw.rect(x - w / 2, y - h / 2, w, h, W); draw.text(x, y, t, { size: 12, align: 'center' }); }
  function pipe(q) { draw.path(q, { width: 1.8 }); var a = q[q.length - 2], b = q[q.length - 1]; draw.arrow((a[0] + b[0]) / 2, (a[1] + b[1]) / 2, b[0], b[1], { width: 1.8 }); }
  if (k === 'Rankine') {
    box(130, 0, 120, 44, 'Boiler'); box(130, 200, 120, 44, 'Condenser'); trap(290, 100, 18, 40, 28); draw.text(290, 100, 'Turb', { size: 11, align: 'center' }); draw.circle(0, 100, 24, W); draw.text(0, 100, 'Pump', { size: 9, align: 'center' });
    pipe([[190, 0], [262, 0], [262, 82]]); pipe([[318, 140], [318, 200], [190, 200]]); pipe([[70, 200], [0, 200], [0, 124]]); pipe([[0, 76], [0, 0], [70, 0]]);
    draw.arrow(130, -66, 130, -22, R); draw.text(140, -52, 'Q_{in}', { size: 13, color: 'red' }); draw.arrow(130, 222, 130, 266, R); draw.text(140, 256, 'Q_{out}', { size: 13, color: 'red' }); draw.arrow(318, 100, 362, 100, B); draw.text(368, 100, 'W_t', { size: 13, color: 'blue' }); draw.arrow(-68, 100, -24, 100, B); draw.text(-74, 100, 'W_p', { size: 13, color: 'blue', align: 'right' });
    num1(-18, 168, 1); num1(-18, 36, 2); num1(226, -18, 3); num1(336, 172, 4);
    lines(-70, 300, ['1→2 pump: s constant', '2→3 boiler: P constant'], 11, 20); lines(175, 300, ['3→4 turbine: s constant', '4→1 condenser: P constant'], 11, 20);
  } else if (k === 'Refrigeration') {
    box(130, 0, 120, 44, 'Condenser'); box(130, 200, 120, 44, 'Evaporator'); trap(290, 100, 40, 18, 28); draw.text(290, 100, 'Comp', { size: 11, align: 'center' }); draw.closed([[-14, 80], [14, 80], [-14, 120], [14, 120]], W);
    pipe([[190, 200], [262, 200], [262, 140]]); pipe([[318, 82], [318, 0], [190, 0]]); pipe([[70, 0], [0, 0], [0, 80]]); pipe([[0, 120], [0, 200], [70, 200]]); draw.text(-22, 100, 'Valve', { size: 11, align: 'right' });
    draw.arrow(130, -22, 130, -66, R); draw.text(140, -52, 'Q_H', { size: 13, color: 'red' }); draw.arrow(130, 266, 130, 222, R); draw.text(140, 252, 'Q_L', { size: 13, color: 'red' }); draw.arrow(362, 100, 318, 100, B); draw.text(368, 100, 'W_c', { size: 13, color: 'blue' });
    num1(226, 218, 1); num1(336, 36, 2); num1(36, -18, 3); num1(-18, 168, 4);
    lines(-70, 300, ['1→2 compressor: s constant', '2→3 condenser: P constant'], 11, 20); lines(175, 300, ['3→4 valve: h constant', '4→1 evaporator: P constant'], 11, 20);
  } else {
    box(150, 0, 130, 44, 'Heat added'); trap(20, 110, 40, 18, 32); draw.text(20, 110, 'Comp', { size: 11, align: 'center' }); trap(280, 110, 18, 40, 32); draw.text(280, 110, 'Turb', { size: 11, align: 'center' }); draw.line(52, 110, 248, 110, { width: 3 });
    pipe([[-12, 220], [-12, 150]]); pipe([[52, 92], [52, 0], [85, 0]]); pipe([[215, 0], [248, 0], [248, 92]]); pipe([[312, 150], [312, 220]]);
    draw.arrow(150, -66, 150, -22, R); draw.text(160, -52, 'Q_{in}', { size: 13, color: 'red' }); draw.arrow(312, 110, 356, 110, B); draw.text(362, 110, 'W_{net}', { size: 13, color: 'blue' });
    num1(-30, 196, 1); num1(34, 46, 2); num1(266, 46, 3); num1(330, 196, 4);
    lines(-70, 256, ['1→2 compressor: s constant', '2→3 heating: P constant'], 11, 20); lines(175, 256, ['3→4 turbine: s constant', '4→1 exhaust: P constant'], 11, 20);
  }
}
function diagram(p) {
  var k = p.k || 'P–v with dome', w = 320, h = 220; draw.arrow(0, 0, w, 0, W); draw.arrow(0, 0, 0, -h, W); draw.text(w + 8, 0, /s /.test(k) ? 's' : 'v', { size: 14 }); draw.text(0, -h - 13, k[0], { size: 14, align: 'center' });
  // the dome: a hump for s, one with a long tail for v
  var q = [], ts = /s /.test(k), cx = ts ? 150 : 105, top = -165; for (var i = 0; i <= 72; i++) { var t = i / 72, x = ts ? 45 + 210 * t : 34 + 262 * t, e = Math.log(Math.max(1e-3, (x - 20) / 85)) / 0.58; q.push([x, Math.min(-2, ts ? top * Math.sin(Math.PI * t) : top * Math.exp(-e * e / 2))]); }
  draw.path(q, { width: 2.4, color: 'blue' }); draw.dot(cx, top, 4); draw.text(cx, top - 16, 'Critical point', { size: 11, align: 'center' });
  var C = { width: 1.9, color: 'red' }, y0 = -84, L = null, R = null, pk = false; for (var j = 1; j < q.length; j++) { if (q[j][0] >= cx) pk = true; if (L === null && q[j][1] <= y0) L = q[j][0]; if (pk && R === null && q[j][1] >= y0) R = q[j][0]; }
  if (k[0] === 'P') draw.path([[L - 14, -205], [L - 6, -140], [L, y0], [R, y0], [R + 30, y0 + 18], [R + 66, y0 + 32], [R + 105, y0 + 42]], C); else draw.path([[Math.max(6, L - 30), y0 + 46], [L - 9, y0 + 12], [L, y0], [R, y0], [R + 18, y0 - 34], [R + 40, y0 - 96]], C);
  draw.text(R + (k[0] === 'P' ? 40 : 46), k[0] === 'P' ? y0 + 8 : y0 - 96, k[0] === 'P' ? 'T constant' : 'P constant', { size: 11, color: 'red' });
  draw.text(ts ? 150 : 132, -26, 'Liquid + vapor', { size: 11, align: 'center' }); draw.text(k[0] === 'P' ? 8 : L - 14, k[0] === 'P' ? -60 : -128, 'Liquid', { size: 11, align: k[0] === 'P' ? 'left' : 'right' }); draw.text(w - 46, -128, 'Vapor', { size: 11 });
  lines(0, 30, ['x = (v - v_f) / (v_g - v_f)' + (ts ? ' = (s - s_f) / (s_g - s_f)' : '')], 12);
}
function pipe(p) {
  var d1 = need(p.d1, 'Diameter 1'), d2 = need(p.d2, 'Diameter 2'), v = need(p.v, 'The speed'), P = need(p.p, 'The pressure'), z = need(p.z, 'The height'), r = need(p.r, 'The density'), g = 9.81; if (d1 <= 0 || d2 <= 0 || r <= 0) throw new Error('Diameters and density have to be more than 0');
  var v2 = v * d1 * d1 / (d2 * d2), P2 = P + (0.5 * r * (v * v - v2 * v2) - r * g * z) / 1000, k = 34 / Math.max(d1, d2), a = d1 * k, b = d2 * k, up = z === 0 ? 0 : z > 0 ? -50 : 50;
  draw.path([[0, -a], [110, -a], [190, up - b], [300, up - b]], W); draw.path([[0, a], [110, a], [190, up + b], [300, up + b]], W);
  draw.arrow(14, 0, 62, 0, { width: 2.2, color: 'blue' }); draw.text(38, -12, 'V_1', { size: 12, color: 'blue', align: 'center' }); draw.arrow(214, up, 282, up, { width: 2.2, color: 'blue' }); draw.text(292, up - b - 14, 'V_2', { size: 12, color: 'blue', align: 'center' });
  draw.line(86, -a, 86, a, { width: 1.2, dash: 'dash', color: 'gray' }); draw.line(206, up - b, 206, up + b, { width: 1.2, dash: 'dash', color: 'gray' }); draw.text(86, -a - 13, '1', { size: 12, align: 'center' }); draw.text(206, up - b - 13, '2', { size: 12, align: 'center' });
  lines(0, Math.max(a, up + b) + 34, ['V_2 = V_1 (d_1 / d_2)^2 = ' + fmt(v2) + ' m/s', 'P_1 + ½'.replace('½', '(1/2)') + ' ρ V_1^2 + ρ g z_1 = P_2 + (1/2) ρ V_2^2 + ρ g z_2', 'P_2 = ' + fmt(P2) + ' kPa', 'Flow: Q = V_1 A_1 = ' + fmt(v * Math.PI * Math.pow(d1 / 100, 2) / 4) + ' m^3/s'], 12);
}
function gas(p) {
  var Rg = { 'Air': 0.287, 'N₂': 0.2968, 'O₂': 0.2598, 'CO₂': 0.1889, 'Helium': 2.0771, 'Steam': 0.4615 }[p.g] || 0.287, v = { P: num(p.P), V: num(p.V), m: num(p.m), T: num(p.T) + 273.15 }, miss = ['P', 'V', 'm', 'T'].filter(function (k) { return !isFinite(v[k]); });
  if (miss.length !== 1) throw new Error(miss.length ? 'Leave just one box empty: that\'s the one it finds' : 'Leave one box empty: that\'s the one it finds');
  var q = miss[0], U = { P: 'kPa', V: 'm^3', m: 'kg', T: 'K' }, e, x; if (q === 'P') { x = v.m * Rg * v.T / v.V; e = 'P = m R T / V'; } else if (q === 'V') { x = v.m * Rg * v.T / v.P; e = 'V = m R T / P'; } else if (q === 'm') { x = v.P * v.V / (Rg * v.T); e = 'm = P V / (R T)'; } else { x = v.P * v.V / (v.m * Rg); e = 'T = P V / (m R)'; }
  if (!isFinite(x) || x <= 0) throw new Error('Those values don\'t give a real answer');
  lines(0, 0, ['P V = m R T,   R = ' + Rg + ' kJ/(kg·K) for ' + String(p.g || 'Air').replace('₂', '_2').toLowerCase().replace('co_2', 'CO_2').replace(/^n_2/, 'N_2').replace(/^o_2/, 'O_2')].concat(['P', 'V', 'm', 'T'].filter(function (k) { return k !== q; }).map(function (k) { return k + ' = ' + fmt(v[k], 4) + ' ' + U[k]; })).concat([e + ' = ' + fmt(x, 4) + ' ' + U[q] + (q === 'T' ? ' = ' + fmt(x - 273.15, 4) + ' °C' : '')]), 13);
  var w = draw.width(e + ' = ' + fmt(x, 4) + ' ' + U[q] + (q === 'T' ? ' = ' + fmt(x - 273.15, 4) + ' °C' : ''), 13); draw.rect(-8, 104 - 15, w + 16, 30, { width: 1.8, color: 'blue' });
}
function place_part(a) { var f = { turbine: turbine, compressor: compressor, pump: pump, nozzle: nozzle, diffuser: diffuser, valve: valve, hx: hx, mixer: mixer, piston: piston, tank: tank, boundary: boundary, heat: heat, work: work, flow: flow }[String(a.part || '').toLowerCase()]; if (!f) throw new Error('Unknown part “' + a.part + '”.'); f(a); return 'Placed ' + a.part + '.'; }

/*addon
{"id":"logic","name":"Logic gates","symbol":"cpu","version":2,
"about":"Gates on the grid, and the big one: type an expression like AB + C' and get its gates wired up with the truth table.",
"buttons":[
 {"name":"AND","symbol":"auto","function":"AND","place":true,"group":"Gates"},{"name":"NAND","symbol":"auto","function":"NAND","place":true,"group":"Gates"},
 {"name":"OR","symbol":"auto","function":"OR","place":true,"group":"Gates"},{"name":"NOR","symbol":"auto","function":"NOR","place":true,"group":"Gates"},
 {"name":"XOR","symbol":"auto","function":"XOR","place":true,"group":"Gates"},{"name":"XNOR","symbol":"auto","function":"XNOR","place":true,"group":"Gates"},
 {"name":"NOT","symbol":"auto","function":"NOT","place":true,"group":"Gates"},{"name":"Buffer","symbol":"auto","function":"BUF","place":true,"group":"Gates"},
 {"name":"Flip-flop","symbol":"auto","function":"DFF","place":true,"group":"Gates"},
 {"name":"From an expression","symbol":"auto","function":"expr","group":"Whole drawings","fields":[{"key":"e","name":"Y =","value":"AB + C'","hint":"AB + C', A xor B, (A+B)'"},{"key":"d","name":"Draw","kind":"choice","choices":["Gates and table","Gates","Truth table"],"value":"Gates and table"}]}],
"tools":[{"name":"place_part","about":"Place a logic gate with its middle at x,y.","params":{"part":"and, nand, or, nor, xor, xnor, not, buffer, dff","x":"x","y":"y","rotate":"Degrees"}}]}
*/
var W = { width: 2.2 }, T = { width: 1.8 };
function bez(p0, p1, p2) { var o = []; for (var k = 0; k <= 14; k++) { var t = k / 14, u = 1 - t; o.push([u * u * p0[0] + 2 * u * t * p1[0] + t * t * p2[0], u * u * p0[1] + 2 * u * t * p1[1] + t * t * p2[1]]); } return o; }
// a gate 56 wide, its output at x + 56; gives where the output wire starts
function gate(kind, x, y, h) {
  h = h || 24; var inv = /^(NAND|NOR|XNOR|NOT)$/.test(kind), k = kind.replace('NAND', 'AND').replace('XNOR', 'XOR').replace('NOR', 'OR'), e;
  if (k === 'AND') { draw.path([[x, y - h], [x + 24, y - h]].concat(draw.arcPts(x + 24, y, 24, h, -90, 90)).concat([[x, y + h], [x, y - h]]), W); e = x + 48; }
  else if (k === 'NOT' || k === 'BUF') { draw.closed([[x + 8, y - 17], [x + 8, y + 17], [x + 42, y]], W); e = x + 42; }
  else { var back = bez([x, y - h], [x + 14, y], [x, y + h]); draw.path(back, W); draw.path(bez([x, y - h], [x + 32, y - h], [x + 52, y]), W); draw.path(bez([x, y + h], [x + 32, y + h], [x + 52, y]), W); if (k === 'XOR') draw.path(back.map(function (q) { return [q[0] - 8, q[1]]; }), W); e = x + 52; }
  if (inv) { draw.circle(e + 4.5, y, 4.5, W); e += 9; } return e;
}
function one(p, kind) { var e = gate(kind, -26, 0), ins = /NOT|BUF/.test(kind) ? [0] : [-12, 12], s = /NOT|BUF/.test(kind) ? -18 : /OR/.test(kind) ? -20 : -26; ins.forEach(function (y) { draw.line(-56.5, y, s, y, T); }); draw.line(e, 0, 56.5, 0, T); }
function AND(p) { one(p, 'AND'); } function NAND(p) { one(p, 'NAND'); } function OR(p) { one(p, 'OR'); } function NOR(p) { one(p, 'NOR'); } function XOR(p) { one(p, 'XOR'); } function XNOR(p) { one(p, 'XNOR'); } function NOT(p) { one(p, 'NOT'); } function BUF(p) { one(p, 'BUF'); }
function DFF(p) { draw.rect(-32, -42, 64, 84, W); draw.line(-62, -22, -32, -22, T); draw.line(-62, 22, -32, 22, T); draw.line(32, -22, 62, -22, T); draw.path([[-32, 14], [-20, 22], [-32, 30]], T); if (!p.icon) { draw.text(-24, -22, 'D', { size: 12 }); draw.text(24, -22, 'Q', { size: 12, align: 'right' }); } }
// AB + C' → a tree of AND / OR / XOR / NOT, chains flattened
function parse(src) {
  var s = String(src).replace(/^\s*[A-Z]\s*=\s*/, '').replace(/\bxnor\b/gi, '≡').replace(/\bxor\b|⊕/gi, '^').replace(/\band\b|[&·*∧]/gi, '·').replace(/\bor\b|[|∨]/gi, '+').replace(/\bnot\b|[~!¬]/gi, '~').replace(/[’′]/g, "'").replace(/\s+/g, ''), i = 0, vars = [];
  if (!s) throw new Error('Type an expression, like AB + C\'');
  function flat(k, l) { var o = []; l.forEach(function (n) { if (n.k === k && k !== 'XNOR') o = o.concat(n.in); else o.push(n); }); return l.length === 1 ? l[0] : { k: k, in: o }; }
  function or() { var l = [xor()]; while (s[i] === '+') { i++; l.push(xor()); } return flat('OR', l); }
  function xor() { var a = and(); while (s[i] === '^' || s[i] === '≡') { var k = s[i] === '^' ? 'XOR' : 'XNOR'; i++; a = { k: k, in: [a, and()] }; } return a; }
  function and() { var l = [not()]; while (i < s.length && (s[i] === '·' || /[A-Za-z(~01]/.test(s[i]))) { if (s[i] === '·') i++; l.push(not()); } return flat('AND', l); }
  function not() { var n; if (s[i] === '~') { i++; n = inv(not()); } else if (s[i] === '(') { i++; n = or(); if (s[i] !== ')') throw new Error('A bracket isn\'t closed'); i++; } else if (/[A-Za-z]/.test(s[i] || '')) { var v = s[i++].toUpperCase(); if (vars.indexOf(v) < 0) vars.push(v); n = { k: 'VAR', v: v }; } else throw new Error(s[i] ? '“' + s[i] + '” doesn\'t belong there' : 'Something is missing at the end'); while (s[i] === "'") { i++; n = inv(n); } return n; }
  function inv(n) { if (n.k === 'NOT') return n.in[0]; if (n.k === 'AND') return { k: 'NAND', in: n.in }; if (n.k === 'OR') return { k: 'NOR', in: n.in }; if (n.k === 'XOR') return { k: 'XNOR', in: n.in }; return { k: 'NOT', in: [n] }; }
  var t = or(); if (i < s.length) throw new Error('“' + s[i] + '” doesn\'t belong there'); vars.sort(); if (vars.length > 5) throw new Error('Up to 5 different letters'); return { t: t, vars: vars };
}
function val(n, v) { if (n.k === 'VAR') return v[n.v]; var a = n.in.map(function (q) { return val(q, v); }); switch (n.k) { case 'NOT': return a[0] ? 0 : 1; case 'AND': return a.every(Boolean) ? 1 : 0; case 'NAND': return a.every(Boolean) ? 0 : 1; case 'OR': return a.some(Boolean) ? 1 : 0; case 'NOR': return a.some(Boolean) ? 0 : 1; case 'XOR': return a.reduce(function (x, y) { return x ^ y; }); default: return a.reduce(function (x, y) { return x ^ y; }) ? 0 : 1; } }
function expr(p) {
  var q = parse(p.e), what = p.d || 'Gates and table', w = 0, title = 'Y = ' + String(p.e).replace(/^\s*[A-Z]\s*=\s*/, '');
  if (what !== 'Truth table') {
    // each input of the tree gets its own row; a gate sits half way between what feeds it
    var row = 0, depth = 0, R = 34, D = 96; (function d(n, k) { depth = Math.max(depth, k); if (n.in) n.in.forEach(function (c) { d(c, k + 1); }); })(q.t, 0);
    if (q.t.k === 'VAR') { draw.text(0, 0, q.t.v, { size: 14, align: 'right' }); draw.line(8, 0, 90, 0, T); draw.text(96, 0, 'Y', { size: 14 }); w = 110; }
    else {
      var X = function (k) { return (depth - k) * D; };
      var lay = function (n, k) {       // returns where its output is
        if (n.k === 'VAR') { var y = row++ * R; draw.text(-14, y, n.v, { size: 14, align: 'right' }); return [-8, y]; }
        var ins = n.in.map(function (c) { return lay(c, k + 1); }), x = X(k) - 30, h = Math.max(22, (n.in.length - 1) * 11 + 11), y0 = (ins[0][1] + ins[ins.length - 1][1]) / 2, m = ins.length, edge = /OR/.test(n.k) ? 5 : n.k === 'NOT' ? 8 : 0;
        ins.forEach(function (o, i) { var yi = y0 + (i - (m - 1) / 2) * (m > 1 ? 22 : 0), dist = Math.abs(i - (m - 1) / 2), bx = x - 12 - (m / 2 - dist) * 9; if (Math.abs(yi - o[1]) < 0.5) draw.line(o[0], o[1], x + edge, yi, T); else draw.path([o, [bx, o[1]], [bx, yi], [x + edge, yi]], T); });
        return [gate(n.k, x, y0, h), y0];
      };
      var out = lay(q.t, 0); draw.line(out[0], out[1], out[0] + 34, out[1], T); draw.text(out[0] + 40, out[1], 'Y', { size: 14 }); w = out[0] + 60;
    }
    draw.text(-24, -36, title, { size: 14 });
  }
  if (what !== 'Gates') {
    var V = q.vars.concat(['Y']), cw = 30, rh = 21, n = 1 << q.vars.length, x0 = what === 'Truth table' ? 0 : w + 26, y0 = what === 'Truth table' ? 0 : -30; if (what === 'Truth table') { draw.text(0, -30, title, { size: 14 }); }
    V.forEach(function (v, c) { draw.text(x0 + (c + 0.5) * cw, y0, v, { size: 13, align: 'center' }); }); draw.line(x0, y0 + 12, x0 + V.length * cw, y0 + 12, { width: 1.8 }); draw.line(x0 + q.vars.length * cw, y0 - 12, x0 + q.vars.length * cw, y0 + 14 + n * rh, { width: 1.8 });
    for (var r = 0; r < n; r++) { var v = {}; q.vars.forEach(function (k, c) { v[k] = (r >> (q.vars.length - 1 - c)) & 1; }); var y = y0 + 25 + r * rh, o = val(q.t, v); q.vars.forEach(function (k, c) { draw.text(x0 + (c + 0.5) * cw, y, String(v[k]), { size: 11, align: 'center' }); }); draw.text(x0 + (q.vars.length + 0.5) * cw, y, String(o), { size: 11, align: 'center', color: o ? 'blue' : undefined, width: o ? 2 : undefined }); }
  }
}
function place_part(a) { var f = { and: AND, nand: NAND, or: OR, nor: NOR, xor: XOR, xnor: XNOR, not: NOT, buffer: BUF, dff: DFF }[String(a.part || '').toLowerCase()]; if (!f) throw new Error('Unknown gate “' + a.part + '”.'); f(a); return 'Placed ' + a.part + '.'; }

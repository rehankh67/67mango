// What every add-on gets, and all it gets. Nothing here reaches the app: an add-on is handed a copy of what it may
// see, and everything it "does" is a list the app checks and then puts on the page as one Undo step.
var __S = {}, __ops = [], __log = [];
var COLORS = { black: '#1d1d1f', gray: '#8e8e93', grey: '#8e8e93', red: '#e5484d', orange: '#f76b15', yellow: '#ffd60a', green: '#30a46c', blue: '#0b6bcb', purple: '#8e4ec6', pink: '#e93d82', teal: '#12a594' };

// ---------- drawing ----------
var draw = (function () {
  function put(pts, s, more) {
    s = s || {};
    var o = { op: 'ink', points: pts };
    if (s.color) o.color = COLORS[s.color] || s.color;
    if (s.width) o.width = s.width;
    if (s.dash) o.dash = s.dash === true ? 'dash' : s.dash;
    if (s.fill) o.fill = COLORS[s.fill] || s.fill;
    if (s.tool) o.tool = s.tool;
    if (more && more.closed) o.closed = true;
    __ops.push(o);
  }
  function arcPts(x, y, rx, ry, a0, a1) {          // degrees, 0 = right, 90 = down (the page's y grows down)
    var n = Math.max(8, Math.min(72, Math.round(Math.abs(a1 - a0) / 6))), o = [];
    for (var k = 0; k <= n; k++) { var t = (a0 + (a1 - a0) * k / n) * Math.PI / 180; o.push([x + rx * Math.cos(t), y + ry * Math.sin(t)]); }
    return o;
  }
  function head(x1, y1, x2, y2, s) {
    var a = Math.atan2(y2 - y1, x2 - x1), h = (s && s.head) || Math.min(13, Math.hypot(x2 - x1, y2 - y1) * 0.45);
    put([[x2 - h * Math.cos(a - 0.42), y2 - h * Math.sin(a - 0.42)], [x2, y2], [x2 - h * Math.cos(a + 0.42), y2 - h * Math.sin(a + 0.42)]], s ? { color: s.color, width: s.width } : s);
  }
  return {
    path: function (pts, s) { put(pts, s); },
    closed: function (pts, s) { put(pts.concat([pts[0]]), s, { closed: true }); },
    line: function (x1, y1, x2, y2, s) { put([[x1, y1], [x2, y2]], s); },
    rect: function (x, y, w, h, s) { put([[x, y], [x + w, y], [x + w, y + h], [x, y + h], [x, y]], s, { closed: true }); },
    circle: function (x, y, r, s) { put(arcPts(x, y, r, r, 0, 360), s, { closed: true }); },
    ellipse: function (x, y, rx, ry, s) { put(arcPts(x, y, rx, ry, 0, 360), s, { closed: true }); },
    arc: function (x, y, r, a0, a1, s) { put(arcPts(x, y, r, r, a0, a1), s); },
    arcPts: arcPts,
    dot: function (x, y, r, s) { s = s || {}; put(arcPts(x, y, r || 3, r || 3, 0, 360), { color: s.color, width: 1, fill: s.color || __S.ink || 'black' }, { closed: true }); },
    arrow: function (x1, y1, x2, y2, s) { put([[x1, y1], [x2, y2]], s); head(x1, y1, x2, y2, s); },
    // arrows at both ends with a label in the middle
    dim: function (x1, y1, x2, y2, label, s) {
      s = s || {}; var a = Math.atan2(y2 - y1, x2 - x1), nx = -Math.sin(a), ny = Math.cos(a), t = 7, st = { color: s.color, width: s.width || 1.4, head: 9 };
      put([[x1, y1], [x2, y2]], st); head(x1, y1, x2, y2, st); head(x2, y2, x1, y1, st);
      put([[x1 + nx * t, y1 + ny * t], [x1 - nx * t, y1 - ny * t]], st); put([[x2 + nx * t, y2 + ny * t], [x2 - nx * t, y2 - ny * t]], st);
      if (label) this.text((x1 + x2) / 2 + (Math.abs(ny) > 0.7 ? 0 : 12), (y1 + y2) / 2 + (Math.abs(ny) > 0.7 ? -13 : 0), label, { size: s.size || 12, align: Math.abs(ny) > 0.7 ? 'center' : 'left', color: s.color });
    },
    // the curved arrow of a moment or a rotation; cw = clockwise
    turn: function (x, y, r, a0, sweep, s) {
      var p = arcPts(x, y, r, r, a0, a0 + sweep), e = p[p.length - 1], b = p[p.length - 2]; put(p, s);
      var a = Math.atan2(e[1] - b[1], e[0] - b[0]), h = 11;
      put([[e[0] - h * Math.cos(a - 0.45), e[1] - h * Math.sin(a - 0.45)], e, [e[0] - h * Math.cos(a + 0.45), e[1] - h * Math.sin(a + 0.45)]], s ? { color: s.color, width: s.width } : s);
    },
    // short slanted lines along an edge: the ground, a wall
    hatch: function (x1, y1, x2, y2, side, s) {
      var L = Math.hypot(x2 - x1, y2 - y1), n = Math.max(2, Math.round(L / 10)), ux = (x2 - x1) / L, uy = (y2 - y1) / L, k = 9 * (side || 1);
      for (var i = 0; i < n; i++) { var t = (i + 0.9) * L / n, x = x1 + ux * t, y = y1 + uy * t; put([[x, y], [x - ux * 8 - uy * k, y - uy * 8 + ux * k]], { color: s && s.color, width: 1.4 }); }
    },
    // ink handwriting. (x, y) is the left end, middle or right end of the line, half way up the capitals.
    // x^2 and sigma_max (or ^{...} _{...}) write small and raised or lowered.
    text: function (x, y, t, s) { s = s || {}; var o = { op: 'text', x: x, y: y, text: String(t), size: s.size || 13, align: s.align || 'left' }; if (s.color) o.color = COLORS[s.color] || s.color; if (s.width) o.width = s.width; __ops.push(o); },
    // a part's name: stays upright and beside the part when the part is turned
    label: function (x, y, t, s) { s = s || {}; s.align = 'auto'; this.text(x, y, t, s); },
    // how wide that text will be
    width: function (t, size) {
      var w = 0, sc = 1, k = (size || 13) / 6, br = false; t = String(t);
      for (var i = 0; i < t.length; i++) {
        var c = t[i];
        if ((c === '^' || c === '_') && i + 1 < t.length) { if (br) { w += adv(t[i + 1]) * k * 0.5; i++; } else if (t[i + 1] === '{') { br = true; sc = 0.66; i++; } else { w += adv(t[i + 1]) * k * 0.66; i++; } continue; }
        if (c === '}' && br) { br = false; sc = 1; continue; }
        w += adv(c) * k * sc;
      }
      return w;
      function adv(c) { var v = (__S.widths || {})[c]; return v === undefined ? 3.2 : v; }
    },
    // takes away what's inside a box, or the ink you had selected (needs "Change the page")
    erase: function (x0, y0, x1, y1) { __ops.push({ op: 'erase', box: [x0, y0, x1, y1] }); },
    replaceSelection: function () { __ops.push({ op: 'unselect' }); }
  };
})();

// ---------- the app ----------
var app = {
  say: function (t) { __ops.push({ op: 'say', text: String(t) }); },
  option: function (k) { var v = (__S.options || {})[k]; return v === undefined ? null : v; },
  storage: function (k, v) {
    var st = __S.store || (__S.store = {});
    if (v === undefined) return st[k] === undefined ? null : st[k];
    if (v === null) { delete st[k]; __ops.push({ op: 'store', key: String(k) }); } else { st[k] = String(v); __ops.push({ op: 'store', key: String(k), value: String(v) }); }
    return v;
  },
  mode: function (on) { __ops.push({ op: 'mode', on: !!on }); },
  // the first add-ons drew with the app's tools: the ones that only touch this page still work
  call: function (name, a) {
    a = a || {};
    var st = { color: a.color, width: a.width };
    if (name === 'read_page') return __S.text === undefined ? { text: 'This add-on isn\'t allowed to read the page.', isError: true } : { text: __S.text, isError: false };
    if (name === 'draw') { (a.strokes || []).forEach(function (p) { draw.path(p, { color: a.color, width: a.width, tool: a.tool === 'highlighter' ? 'hl' : undefined }); }); return { text: 'ok', isError: false }; }
    if (name === 'handwrite' || name === 'write_text') { var z = a.size || 16; String(a.text).split('\n').forEach(function (l, i) { draw.text(+a.x, +a.y + z / 2 + i * z * 1.8, l, { size: z, color: a.color }); }); return { text: 'ok', isError: false }; }
    if (name === 'draw_shape') {
      var x = +a.x1, y = +a.y1, x2 = +a.x2, y2 = +a.y2;
      if (a.shape === 'arrow') draw.arrow(x, y, x2, y2, st); else if (a.shape === 'rect') draw.rect(x, y, x2 - x, y2 - y, st);
      else if (a.shape === 'ellipse') draw.ellipse((x + x2) / 2, (y + y2) / 2, Math.abs(x2 - x) / 2, Math.abs(y2 - y) / 2, st); else draw.line(x, y, x2, y2, st);
      return { text: 'ok', isError: false };
    }
    if (name === 'highlight') { var b = a.box || [a.x1 || a.x, a.y1 || a.y, a.x2, a.y2], m = (b[1] + b[3]) / 2; draw.path([[b[0], m], [b[2], m]], { tool: 'hl', color: a.color || 'yellow', width: Math.min(60, Math.abs(b[3] - b[1])) }); return { text: 'ok', isError: false }; }
    if (name === 'erase') { draw.erase(+a.x1, +a.y1, +a.x2, +a.y2); return { text: 'ok', isError: false }; }
    return { text: 'Add-ons can\'t use ' + name + '.', isError: true };
  }
};
var console = { log: function () { if (__log.length < 200) __log.push(Array.prototype.slice.call(arguments).map(function (x) { return typeof x === 'string' ? x : JSON.stringify(x); }).join(' ').slice(0, 500)); } };

// ---------- numbers ----------
// "4.7k", "10 uF", "2.2e3", "1/3" -> a number (NaN when it isn't one)
function num(t) {
  if (typeof t === 'number') return t;
  t = String(t === undefined || t === null ? '' : t).trim().replace(/\u2212/g, '-').replace(/,(?=\d{3}\b)/g, '');
  var f = /^(-?[\d.]+)\s*\/\s*([\d.]+)$/.exec(t); if (f) return +f[1] / +f[2];
  var m = /^([-+]?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?)\s*([pnuµμmkKMGT]?)/i.exec(t); if (!m) return NaN;
  var k = { p: 1e-12, n: 1e-9, u: 1e-6, 'µ': 1e-6, 'μ': 1e-6, m: 1e-3, k: 1e3, K: 1e3, M: 1e6, G: 1e9, T: 1e12 }[m[2]];
  var rest = t.slice(m[0].length);
  // a lone "m" followed by nothing is milli in 4.7m but metres in "3 m": a space before it means the unit
  if (m[2] === 'm' && /\s/.test(m[0])) k = /^[AVWFHs]/.test(rest) ? 1e-3 : 1;
  return +m[1] * (k === undefined ? 1 : k);
}
// 3 significant figures without trailing zeros: 0.00470 -> "0.0047", 1234 -> "1230"
function fmt(v, sig) {
  if (!isFinite(v)) return '?';
  if (Math.abs(v) < 1e-12) return '0';
  var s = Number(v.toPrecision(sig || 3)); var a = Math.abs(s);
  if (a >= 1e6 || a < 1e-4) { var e = Math.floor(Math.log10(a)); return fmt(s / Math.pow(10, e), sig) + '×10^{' + e + '}'; }
  return String(s);
}
// with an engineering prefix: eng(4700, 'Ω') -> "4.7 kΩ"
function eng(v, unit, sig) {
  if (!isFinite(v)) return '?'; if (v === 0) return '0 ' + unit;
  var P = [[1e9, 'G'], [1e6, 'M'], [1e3, 'k'], [1, ''], [1e-3, 'm'], [1e-6, 'μ'], [1e-9, 'n'], [1e-12, 'p']], a = Math.abs(Number(v.toPrecision(sig || 3)));
  for (var i = 0; i < P.length; i++) if (a >= P[i][0] || i === P.length - 1) return fmt(v / P[i][0], sig) + ' ' + P[i][1] + unit;
}
// math as you'd write it: calc('2x^2 - sin(y)') -> function ({x:1, y:2}). Throws a readable error.
function calc(src) {
  var s = String(src).replace(/\u2212/g, '-').replace(/[·×]/g, '*').replace(/π/g, 'pi').replace(/²/g, '^2').replace(/³/g, '^3').replace(/√/g, 'sqrt'), i = 0;
  var F = { sin: Math.sin, cos: Math.cos, tan: Math.tan, asin: Math.asin, acos: Math.acos, atan: Math.atan, sinh: Math.sinh, cosh: Math.cosh, tanh: Math.tanh, sqrt: Math.sqrt, exp: Math.exp, ln: Math.log, log: Math.log10, abs: Math.abs };
  var N = Object.keys(F).sort(function (a, b) { return b.length - a.length; });
  function ws() { while (i < s.length && /\s/.test(s[i])) i++; }
  function fail(w) { throw new Error('Can\'t read “' + src + '”' + (w ? ': ' + w : '')); }
  function sum() { var a = prod(); for (;;) { ws(); var c = s[i]; if (c !== '+' && c !== '-') return a; i++; a = (function (a, b, c) { return c === '+' ? function (v) { return a(v) + b(v); } : function (v) { return a(v) - b(v); }; })(a, prod(), c); } }
  function prod() {
    var a = unary();
    for (;;) {
      ws(); var c = s[i], b;
      if (c === '*' || c === '/') { i++; b = unary(); } else if (c !== undefined && /[\w(.]/.test(c)) { c = '*'; b = pow(); } else return a;
      a = (function (a, b, c) { return c === '*' ? function (v) { return a(v) * b(v); } : function (v) { return a(v) / b(v); }; })(a, b, c);
    }
  }
  function unary() { ws(); if (s[i] === '-') { i++; var a = unary(); return function (v) { return -a(v); }; } if (s[i] === '+') { i++; return unary(); } return pow(); }
  function pow() { var a = atom(); ws(); if (s[i] === '^') { i++; var b = unary(); return function (v) { return Math.pow(a(v), b(v)); }; } return a; }
  function atom() {
    ws(); var c = s[i];
    if (c === undefined) fail('something is missing at the end');
    if (c === '(') { i++; var a = sum(); ws(); if (s[i] !== ')') fail('a bracket isn\'t closed'); i++; return a; }
    var m = /^(\d+\.?\d*|\.\d+)(e[-+]?\d+(?![\w.]))?/i.exec(s.slice(i)); if (m) { i += m[0].length; var n = +m[0]; return function () { return n; }; }
    var r = s.slice(i);
    for (var k = 0; k < N.length; k++) if (r.indexOf(N[k]) === 0) {
      i += N[k].length; ws(); var g = F[N[k]], q = null;
      if (s[i] === '^') { i++; q = atom(); ws(); }
      var x; if (s[i] === '(') x = atom(); else x = pow();
      return q ? function (v) { return Math.pow(g(x(v)), q(v)); } : function (v) { return g(x(v)); };
    }
    if (r.indexOf('pi') === 0) { i += 2; return function () { return Math.PI; }; }
    if (/^e(?![a-z])/.test(r)) { i++; return function () { return Math.E; }; }
    var w = /^[A-Za-z]/.exec(r); if (w) { i++; if (s[i] === "'") { i++; w = [w[0] + "'"]; } var nm = w[0]; return function (v) { if (v[nm] === undefined) throw new Error('What is ' + nm + '?'); return v[nm]; }; }
    fail('“' + c + '” doesn\'t belong there');
  }
  var out = sum(); ws(); if (i < s.length) fail('“' + s[i] + '” doesn\'t belong there');
  return out;
}
// round tick steps for an axis: 1, 2, 5, 10…
function ticks(lo, hi, n) { var r = (hi - lo) / (n || 5), p = Math.pow(10, Math.floor(Math.log10(r))), q = r / p, st = (q < 1.5 ? 1 : q < 3.5 ? 2 : q < 7.5 ? 5 : 10) * p, o = []; for (var v = Math.ceil(lo / st - 1e-9) * st; v <= hi + st * 1e-9; v += st) o.push(Math.abs(v) < st * 1e-6 ? 0 : v); return o; }

// axes with round ticks and numbers, in a box (x, y = top left). Gives back where a value lands: {X(v), Y(v)}.
function axes(o) {
  var x = o.x || 0, y = o.y || 0, w = o.w || 380, h = o.h || 250, a = { x0: o.xmin, x1: o.xmax, y0: o.ymin, y1: o.ymax }, z = o.size || 10, G = { color: '#c7c7cc', width: 0.8 };
  var X = function (v) { return x + (v - a.x0) / (a.x1 - a.x0) * w; }, Y = function (v) { return y + h - (v - a.y0) / (a.y1 - a.y0) * h; };
  var tx = o.noX ? [] : ticks(a.x0, a.x1, Math.max(3, Math.round(w / 65))), ty = o.noY ? [] : ticks(a.y0, a.y1, Math.max(3, Math.round(h / 48)));
  if (o.grid) { tx.forEach(function (v) { draw.line(X(v), y, X(v), y + h, G); }); ty.forEach(function (v) { draw.line(x, Y(v), x + w, Y(v), G); }); }
  // the axes cross at zero when it's inside, otherwise along the edges
  var ax = a.x0 < 0 && a.x1 > 0 && !o.edge ? X(0) : x, ay = a.y0 < 0 && a.y1 > 0 && !o.edge ? Y(0) : y + h;
  draw.arrow(x, ay, x + w + 14, ay, { width: 1.8, head: 9 }); draw.arrow(ax, y + h, ax, y - 14, { width: 1.8, head: 9 });
  tx.forEach(function (v) { if (Math.abs(X(v) - ax) < 2 && ax > x) return; draw.line(X(v), ay - 3, X(v), ay + 3, { width: 1.3 }); draw.text(X(v), ay + 11, fmt(v, 4), { size: z, align: 'center', width: 1.1 }); });
  ty.forEach(function (v) { if (Math.abs(Y(v) - ay) < 2 && (ax > x || ay < y + h)) return; draw.line(ax - 3, Y(v), ax + 3, Y(v), { width: 1.3 }); draw.text(ax - 7, Y(v), fmt(v, 4), { size: z, align: 'right', width: 1.1 }); });
  if (o.xlabel) draw.text(x + w + 20, ay, o.xlabel, { size: 13 }); if (o.ylabel) draw.text(ax + (ax > x ? 9 : 0), y - 24, o.ylabel, { size: 13, align: ax > x ? 'left' : 'center' });
  return { X: X, Y: Y, x: x, y: y, w: w, h: h, x0: a.x0, x1: a.x1, y0: a.y0, y1: a.y1,
    // a curve, cut where it leaves the box
    curve: function (pts, s) {
      var run = []; function end() { if (run.length > 1) draw.path(run, s); run = []; }
      pts.forEach(function (p, i) {
        var ok = isFinite(p[0]) && isFinite(p[1]), inside = ok && p[1] >= a.y0 - 1e-9 && p[1] <= a.y1 + 1e-9 && p[0] >= a.x0 - 1e-9 && p[0] <= a.x1 + 1e-9, q = pts[i - 1];
        if (!inside) { if (run.length && ok && q) { var c = cut(q, p); if (c) run.push([X(c[0]), Y(c[1])]); } end(); return; }
        if (!run.length && q && isFinite(q[0]) && isFinite(q[1])) { var d = cut(p, q); if (d) run.push([X(d[0]), Y(d[1])]); }
        run.push([X(p[0]), Y(p[1])]);
      }); end();
      function cut(u, v) { var t = 1; if (v[1] > a.y1) t = Math.min(t, (a.y1 - u[1]) / (v[1] - u[1])); if (v[1] < a.y0) t = Math.min(t, (a.y0 - u[1]) / (v[1] - u[1])); if (v[0] > a.x1) t = Math.min(t, (a.x1 - u[0]) / (v[0] - u[0])); if (v[0] < a.x0) t = Math.min(t, (a.x0 - u[0]) / (v[0] - u[0])); return t > 0 && t < 1 ? [u[0] + (v[0] - u[0]) * t, u[1] + (v[1] - u[1]) * t] : null; }
    } };
}
function lines(x, y, list, size, gap) { list.forEach(function (t, i) { draw.text(x, y + i * (gap || (size || 13) * 2), t, { size: size || 13 }); }); return y + list.length * (gap || (size || 13) * 2); }
function need(v, what) { var n = num(v); if (!isFinite(n)) throw new Error(what + ' needs a number'); return n; }
// how far down the drawing goes so far
function bottom() { var y = -1e9; __ops.forEach(function (o) { if (o.points) o.points.forEach(function (q) { y = Math.max(y, q[1]); }); if (o.op === 'text') y = Math.max(y, o.y + o.size / 2); }); return y < -1e8 ? 0 : y; }

// The app calls this with everything as text, and gets text back.
function __run(json) {
  __S = JSON.parse(json); __ops = []; __log = [];
  var ret = null, error = null;
  try {
    var f = (typeof globalThis !== 'undefined' ? globalThis : this)[__S.fn];
    if (typeof f !== 'function') error = 'There\'s no function ' + __S.fn + '().';
    else ret = f(__S.arg || {});
  } catch (e) { error = String((e && e.message) || e).slice(0, 400); }
  if (ret === undefined) ret = null;
  return JSON.stringify({ ops: __ops, ret: ret, log: __log, error: error });
}

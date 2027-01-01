/*addon
{"id":"pagekit","name":"Page kit","symbol":"auto:header","version":1,"can":["read"],
"about":"A heading with your name, course and date, boxes around answers, checklists, note layouts and dividers. It remembers your name and course.",
"buttons":[
 {"name":"Heading","symbol":"auto","function":"header","at":"page","group":"Top of the page","fields":[{"key":"name","name":"Your name","value":"","keep":true},{"key":"course","name":"Course","value":"","keep":true},{"key":"title","name":"Title","value":"","hint":"Homework 4"},{"key":"date","name":"Date it","kind":"switch","value":"1"},{"key":"num","name":"Page number","kind":"switch","value":"1"}]},
 {"name":"Date","symbol":"calendar","function":"date","at":"page","group":"Top of the page"},
 {"name":"Frame","symbol":"auto","function":"frame","at":"page","group":"Top of the page"},
 {"name":"Box the answer","symbol":"auto","function":"boxit","at":"page","group":"While you work"},
 {"name":"Problem heading","symbol":"number","function":"problem","group":"While you work","fields":[{"key":"n","name":"Problem","value":"1"},{"key":"line","name":"Line across the page","kind":"switch","value":"1"}]},
 {"name":"Checklist","symbol":"checklist","function":"checklist","group":"While you work","fields":[{"key":"d","name":"Things to do, one a line","kind":"lines","value":"","hint":"leave empty for blank boxes"},{"key":"n","name":"Empty boxes","value":"5","kind":"number"}]},
 {"name":"Divider","symbol":"auto","function":"divider","place":true,"group":"While you work"},
 {"name":"Cornell notes","symbol":"auto","function":"cornell","at":"page","group":"Layouts"},
 {"name":"Two columns","symbol":"auto","function":"columns","at":"page","group":"Layouts"},
 {"name":"Week","symbol":"auto","function":"week","at":"page","group":"Layouts"}]}
*/
function size(p) { return p.page || { width: 800, height: 1035, number: 1 }; }
function today() { var d = new Date(), M = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'June', 'July', 'Aug', 'Sept', 'Oct', 'Nov', 'Dec']; return M[d.getMonth()] + ' ' + d.getDate() + ', ' + d.getFullYear(); }
function header(p) {
  var P = size(p), w = P.width, L = [p.name, p.course].filter(Boolean).join('  ·  '); draw.line(40, 62, w - 40, 62, { width: 1.8 });
  if (L) draw.text(44, 42, L, { size: 13 }); if (p.title) draw.text(w / 2, 42, p.title, { size: 17, align: 'center' });
  var r = [+p.date ? today() : '', +p.num ? 'p. ' + P.number : ''].filter(Boolean).join('   '); if (r) draw.text(w - 44, 42, r, { size: 13, align: 'right' }); if (!L && !p.title && !r) throw new Error('Fill in at least one line');
}
function date(p) { draw.text(size(p).width - 44, 32, today(), { size: 13, align: 'right', color: 'gray' }); }
function frame(p) { var P = size(p); draw.rect(28, 28, P.width - 56, P.height - 56, { width: 1.8 }); }
function boxit(p) {
  if (p.icon) { draw.text(0, 0, '42', { size: 22, align: 'center' }); draw.rect(-36, -22, 72, 44, { width: 2, color: 'blue' }); return; }
  var b = p.selection; if (!b) { var m, last = null, re = /\n  (-?\d+),(-?\d+),(-?\d+),(-?\d+): /g; while ((m = re.exec(p.text || ''))) { if (!last || +m[4] > last[3]) last = [+m[1], +m[2], +m[3], +m[4]]; } b = last; }
  if (!b) { app.say('Lasso your answer first, then tap this again'); return; }
  draw.rect(b[0] - 12, b[1] - 10, b[2] - b[0] + 24, b[3] - b[1] + 20, { width: 2, color: 'blue' });
}
function problem(p) { var t = /^\d/.test(String(p.n)) ? 'Problem ' + p.n : String(p.n || 'Problem'); draw.text(0, 0, t, { size: 18 }); draw.line(0, 17, +p.line ? size(p).width - 120 : draw.width(t, 18), 17, { width: 1.8 }); }
function checklist(p) { var l = String(p.d || '').split('\n').map(function (s) { return s.trim(); }).filter(Boolean).slice(0, 25), n = l.length || Math.max(1, Math.min(25, Math.round(num(p.n) || 5))); for (var i = 0; i < n; i++) { draw.rect(0, i * 32, 16, 16, { width: 1.8 }); if (l[i]) draw.text(28, i * 32 + 8, l[i], { size: 13 }); else draw.line(28, i * 32 + 18, 320, i * 32 + 18, { width: 0.9, color: 'gray' }); } }
function divider(p) { var w = 320; draw.line(-w, 0, -14, 0, { width: 1.6 }); draw.line(14, 0, w, 0, { width: 1.6 }); draw.closed([[0, -6], [6, 0], [0, 6], [-6, 0]], { width: 1.6, fill: p.ink || 'black' }); }
function cornell(p) { var P = size(p), x = P.width * 0.28, y = P.height * 0.8; draw.line(30, 76, P.width - 30, 76, { width: 1.8 }); draw.line(x, 76, x, y, { width: 1.8 }); draw.line(30, y, P.width - 30, y, { width: 1.8 }); if (!p.icon) { draw.text(40, 94, 'Questions', { size: 11, color: 'gray' }); draw.text(x + 12, 94, 'Notes', { size: 11, color: 'gray' }); draw.text(40, y + 18, 'Summary', { size: 11, color: 'gray' }); } }
function columns(p) { var P = size(p); draw.line(P.width / 2, 40, P.width / 2, P.height - 40, { width: 1.6, color: 'gray' }); }
function week(p) { var P = size(p), y0 = 90, h = (P.height - y0 - 40) / 4, w = (P.width - 60) / 2; ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday', 'Notes'].forEach(function (d, i) { var x = 30 + (i % 2) * w, y = y0 + Math.floor(i / 2) * h; draw.rect(x, y, w, h, { width: 1.5 }); if (!p.icon) draw.text(x + 12, y + 18, d, { size: 13 }); }); if (!p.icon) draw.text(P.width / 2, 58, 'Week of', { size: 18, align: 'right' }); }

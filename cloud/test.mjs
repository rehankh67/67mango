// The connector and the rooms, against a local server:  npx wrangler dev --port 8799 &  node test.mjs
const B='http://localhost:8799', W='ws://localhost:8799'
const ok=(n,c)=>{console.log((c?'ok  ':'FAIL')+' '+n); if(!c)process.exitCode=1}
const open=u=>new Promise((r,j)=>{const w=new WebSocket(u); w.q=[]; w.wait=[]; w.onmessage=e=>{const m=JSON.parse(e.data); const f=w.wait.shift(); f?f(m):w.q.push(m)}; w.onopen=()=>r(w); w.onerror=e=>j(e); w.closed=new Promise(x=>w.onclose=e=>x(e.code))})
const next=w=>w.q.length?Promise.resolve(w.q.shift()):new Promise(r=>w.wait.push(r))
const K='k'.repeat(40)
const mcp=(m,p)=>fetch(`${B}/mcp/${K}`,{method:'POST',body:JSON.stringify({jsonrpc:'2.0',id:1,method:m,params:p})}).then(r=>r.json())
// export link
let r=await fetch(`${B}/up/${K}?dir=out&name=HW%203.pdf`,{method:'POST',body:new Uint8Array(1300000).fill(7),headers:{'Content-Type':'application/pdf'}}).then(r=>r.json())
ok('export link has no key', r.link.includes('/f/')&&!r.link.includes(K))
let d=await fetch(r.link); ok('export downloads whole', (await d.arrayBuffer()).byteLength===1300000 && d.headers.get('content-disposition').includes('HW 3.pdf'))
ok('wrong token refused',(await fetch(`${B}/f/${'a'.repeat(48)}`)).status===404)
ok('internal path not reachable',(await fetch(`${B}/_file?name=x`,{method:'PUT',body:'x'})).status===404)
// reconnect: old socket still around
const serve=w=>{w.onmessage=e=>{const m=JSON.parse(e.data); if(m.id)w.send(JSON.stringify({id:m.id,result:{content:[{type:'text',text:w.n}]}}))}}
const a=await open(`${W}/ipad/${K}`); a.n='old'; serve(a); const b=await open(`${W}/ipad/${K}`); b.n='new'; serve(b)
r=await mcp('tools/call',{name:'x'}); ok('call goes to the newest iPad link', r.result.content[0].text==='new')
r=await fetch(`${B}/up/${K}?name=a.pdf`,{method:'POST',body:'hi'}).then(r=>r.json()); ok('import still links and calls', r.imported===true)
// rooms
const j=await fetch(`${B}/room/new`,{method:'POST',body:'{}'}).then(r=>r.json())
const ws=(t,dv,s=0,v=2)=>open(`${W}/room/${j.room}/ws?t=${t}&d=${dv}&n=N&c=%23007aff&s=${s}&v=${v}`)
const info=(t,dv)=>fetch(`${B}/room/${j.room}/info?d=${dv}`,{headers:{'x-token':t}}).then(async r=>[r.status,await r.text()])
const o=await ws(j.owner,'ownerdevice1'); ok('hello', (await next(o)).t==='hello')
const e=await ws(j.edit,'editdevice01'); await next(e); await next(o)
const body='x'.repeat(4000); for(let i=0;i<2300;i++) o.send(JSON.stringify({t:'op',id:'id-'+String(i).padStart(8,'0'),body}))
let last=0; while(last<2300){const m=await next(e); if(m.t==='op')last=m.seq}
ok('live ops arrive',last===2300)
const l=await ws(j.edit,'latedevice01'); const h=await next(l); let n=h.ops.length, sz=JSON.stringify(h).length, seq=h.ops.at(-1).seq, order=true
while(n<2300){const m=await next(l); if(m.t==='op'){ if(m.seq!==seq+1||!m.late)order=false; seq=m.seq; n++}}
ok(`late joiner gets all 2300 (first message ${sz} bytes, in order)`, order&&sz<1048576&&n===2300)
e.q.length=0; e.send(JSON.stringify({t:'op',id:'big-00000001',body:'y'.repeat(950000)})); let m; do m=await next(e); while(m.t!=='nack'); ok('too-big change is answered', m.why==='big'&&m.id==='big-00000001')
e.q.length=0; e.send('{"t":"ping"}'); do m=await next(e); while(m.t!=='pong'); ok('ping',true)
o.send(JSON.stringify({t:'kick',d:'editdevice01'})); ok('removed device is closed',(await e.closed)===4004)
let back='in'; try{ await ws(j.edit,'editdevice01') }catch{back='out'} ok('and cannot come back', back==='out')
ok('the room says they were removed', (await info(j.edit,'editdevice01')).join().startsWith('403,The owner removed you'))
ok('others are fine', (await info(j.edit,'latedevice01'))[0]===200)
ok('a wrong link is said to be off', (await info('z'.repeat(32),'latedevice01')).join().startsWith('403,This share link'))
o.q.length=0; o.send(JSON.stringify({t:'revoke',which:'view'})); do m=await next(o); while(m.t!=='token')
let sneak='in'; try{ await ws(j.edit,'editdevice01') }catch{sneak='out'} ok('turning off the other link keeps them out', sneak==='out')
o.q.length=0; o.send(JSON.stringify({t:'revoke',which:'edit'})); do m=await next(o); while(m.t!=='token')
let again='in'; try{ const x=await ws(m.token,'editdevice01'); }catch{again='out'} ok('a new link lets them in again', again==='in')
// snapshot
const big=new Uint8Array(5_400_000).map((_, i)=>i%251); await fetch(`${B}/room/${j.room}/snap?seq=100`,{method:'PUT',headers:{'x-token':j.owner},body:big})
d=await fetch(`${B}/room/${j.room}/snap`,{headers:{'x-token':j.owner}}); const g=new Uint8Array(await d.arrayBuffer()); ok('full copy comes back whole', d.headers.get('x-seq')==='100'&&g.length===big.length&&g.every((v,i)=>v===i%251))
// far behind, with a lot after the full copy: an older app gets it in one message, as before; the new one in parts
const old=await ws(j.owner,'olddevice001',0,1); const oh=await next(old); ok('older app: everything after the copy at once', oh.snap===100&&oh.ops.length===2200)
const nw=await ws(j.owner,'newdevice001',0,2); const nh=await next(nw); ok('new app: in parts', nh.snap===100&&nh.ops.length<2200&&nh.ops[0].seq===101)
// reports
let codes=[]; for(let i=0;i<62;i++) codes.push((await fetch(`${B}/report`,{method:'POST',body:JSON.stringify({text:'t'})})).status); ok('report flood stops', codes.slice(0,60).every(c=>c===200)&&codes[61]===429)
process.exit()

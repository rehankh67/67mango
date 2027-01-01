/**
 * Shared notebooks and folders: one Durable Object ("Room") per share.
 *
 * Everything people write is encrypted on their iPads with a key that only travels in links' #fragments, so this
 * server stores and relays sealed boxes it can't read. It knows only: who is in the room (a device id, the name
 * and colour they picked), what each person may do, and the order of changes.
 *
 *   POST /room/new                        → { room, owner, edit, view }  (tokens; the owner keeps all three)
 *   GET  /j/<room>~<token>  (and /v/…)    → a page that opens the app (the key stays in the link's #fragment)
 *   WS   /room/<room>/ws?t=&d=&n=&c=&s=   → live: changes, presence, the writing in progress
 *   GET|PUT /room/<room>/snap?t=          → the latest full copy (sealed), with the change number it covers
 *   GET|PUT /room/<room>/blob/<name>?t=&p=&n=  → pictures and PDFs, in parts of up to 1 MB
 *
 * Tokens are long random secrets; only their SHA-256 is stored. View-only people get changes but can't send any.
 */
export interface RoomEnv { ROOM: DurableObjectNamespace }

const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "GET, PUT, POST, OPTIONS" }
const ID = /^[A-Za-z0-9_-]{10,40}$/
const TOK = /^[A-Za-z0-9_-]{20,64}$/

export function roomRoute(req: Request, env: RoomEnv): Promise<Response> | Response | null {
  const url = new URL(req.url)
  if (url.pathname === "/room/new" && req.method === "POST") {
    const id = rnd(16)
    return env.ROOM.get(env.ROOM.idFromName(id)).fetch(new Request(`${url.origin}/room/${id}/init`, { method: "POST", body: req.body, headers: req.headers }))
  }
  const j = url.pathname.match(/^\/(j|v|f|n)\/([A-Za-z0-9_-]{10,40})~([A-Za-z0-9_-]{20,64})\/?$/)
  if (j) return landing(j[1], j[2], j[3])
  const m = url.pathname.match(/^\/room\/([A-Za-z0-9_-]{10,40})\/(ws|snap|blob|info)(?:\/([A-Za-z0-9._-]{1,120}))?\/?$/)
  if (m) return env.ROOM.get(env.ROOM.idFromName(m[1])).fetch(req)
  return null
}

function rnd(n: number): string {
  const b = new Uint8Array(n); crypto.getRandomValues(b)
  return btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "")
}
async function sha(t: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(t))
  return [...new Uint8Array(d)].map(x => x.toString(16).padStart(2, "0")).join("")
}
function landing(kind: string, room: string, tok: string): Response {
  const what = kind === "v" ? "view" : kind === "f" ? "folder" : "notebook"
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Join on Superior Notes</title><style>body{font:17px -apple-system,system-ui,sans-serif;margin:0;display:grid;place-items:center;min-height:100vh;background:#f5f5f7;color:#1d1d1f}
main{max-width:420px;padding:32px;text-align:center}a.b{display:block;margin:18px 0;padding:14px;border-radius:14px;background:#007aff;color:#fff;text-decoration:none;font-weight:600}
p{color:#6e6e73;line-height:1.45}</style></head><body><main><h1>Superior Notes</h1>
<p>You've been invited to a shared ${what}. Open it in Superior Notes on your iPad.</p>
<a class="b" id="go" href="#">Open in Superior Notes</a><p>No app yet? Get it, then tap this link again. Joining is free.</p></main>
<script>var k=location.hash.slice(1);var u="superiornotes://join?k=${kind}&r=${room}&t=${tok}&x="+encodeURIComponent(k);document.getElementById("go").href=u;setTimeout(function(){location.href=u},300)</script></body></html>`
  return new Response(html, { headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" } })
}

type Member = { d: string; n: string; c: string; role: string; seen: number }

export class Room {
  private sql: SqlStorage
  constructor(private state: DurableObjectState, _env: RoomEnv) {
    this.sql = state.storage.sql
    // keeps connections alive without waking the room
    state.setWebSocketAutoResponse(new WebSocketRequestResponsePair('{"t":"ping"}', '{"t":"pong"}'))
    this.sql.exec(`CREATE TABLE IF NOT EXISTS ops (seq INTEGER PRIMARY KEY AUTOINCREMENT, sender TEXT, at INTEGER, body TEXT)`)
    this.sql.exec(`CREATE TABLE IF NOT EXISTS blobs (name TEXT, part INTEGER, parts INTEGER, data BLOB, PRIMARY KEY (name, part))`)
    this.sql.exec(`CREATE TABLE IF NOT EXISTS snap (part INTEGER PRIMARY KEY, parts INTEGER, seq INTEGER, data BLOB)`)
  }

  private async role(tok: string | null): Promise<string | null> {
    if (!tok || !TOK.test(tok)) return null
    const h = await sha(tok)
    const t = await this.state.storage.get<Record<string, string>>("tokens")
    if (!t) return null
    return h === t.owner ? "owner" : h === t.edit ? "edit" : h === t.view ? "view" : null
  }

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url)
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
    const [, room, part, name] = url.pathname.match(/^\/room\/([A-Za-z0-9_-]{10,40})\/(init|ws|snap|blob|info)(?:\/([A-Za-z0-9._-]{1,120}))?\/?$/) ?? []
    if (!room) return new Response("Not found", { status: 404, headers: CORS })
    if (part === "init") return this.init(room)
    const role = await this.role(url.searchParams.get("t") ?? req.headers.get("x-token"))
    if (!role) return new Response("This share link has been turned off or isn't right.", { status: 403, headers: CORS })
    if (part === "ws") return this.join(req, url, role)
    if (part === "info" && role !== "owner" && await this.isBanned(url.searchParams.get("d") ?? "")) return this.removed()
    if (part === "info") return Response.json({ role, seq: this.lastSeq(), members: await this.members() }, { headers: CORS })
    if (part === "snap") return req.method === "PUT" ? this.putSnap(req, url, role) : this.getSnap()
    if (part === "blob" && name) return req.method === "PUT" ? this.putBlob(req, url, role, name) : this.getBlob(name, url)
    return new Response("Not found", { status: 404, headers: CORS })
  }

  private async init(room: string): Promise<Response> {
    if (await this.state.storage.get("tokens")) return new Response("Exists", { status: 409, headers: CORS })
    const owner = rnd(24), edit = rnd(24), view = rnd(24)
    await this.state.storage.put("tokens", { owner: await sha(owner), edit: await sha(edit), view: await sha(view) })
    await this.state.storage.put("made", Date.now())
    return Response.json({ room, owner, edit, view }, { headers: CORS })
  }

  private lastSeq(): number { return (this.sql.exec(`SELECT MAX(seq) AS s FROM ops`).one().s as number | null) ?? 0 }
  private async members(): Promise<Member[]> {
    const m = (await this.state.storage.get<Record<string, Member>>("members")) ?? {}
    const online = new Set(this.state.getWebSockets().map(w => (w.deserializeAttachment() as any)?.d))
    return Object.values(m).map(x => ({ ...x, online: online.has(x.d) } as any))
  }

  private async isBanned(d: string): Promise<boolean> { return !!((await this.state.storage.get<Record<string, string>>("banned")) ?? {})[d] }
  private removed(): Response { return new Response("The owner removed you.", { status: 403, headers: CORS }) }

  private async join(req: Request, url: URL, role: string): Promise<Response> {
    if (req.headers.get("Upgrade") !== "websocket") return new Response("Expected a WebSocket", { status: 426, headers: CORS })
    const d = (url.searchParams.get("d") ?? "").slice(0, 64), n = (url.searchParams.get("n") ?? "Someone").slice(0, 40), c = (url.searchParams.get("c") ?? "#007aff").slice(0, 9)
    if (!ID.test(d)) return new Response("Bad device", { status: 400, headers: CORS })
    const since = Math.max(0, Number(url.searchParams.get("s") ?? "0") || 0)
    // removed by the owner: this device stays out until the owner makes a new link
    if (role !== "owner" && await this.isBanned(d)) return this.removed()
    const pair = new WebSocketPair()
    this.state.acceptWebSocket(pair[1])
    pair[1].serializeAttachment({ d, n, c, role })
    const m = (await this.state.storage.get<Record<string, Member>>("members")) ?? {}
    m[d] = { d, n, c, role: role === "owner" ? "owner" : m[d]?.role === "owner" ? "owner" : role, seen: Date.now() }
    await this.state.storage.put("members", m)
    // catch up: everything after what this device has (from the latest full copy when it's too far behind)
    const snapSeq = (this.sql.exec(`SELECT seq FROM snap WHERE part = 0`).toArray()[0]?.seq as number | undefined) ?? 0
    const from = since < snapSeq ? snapSeq : since
    const members = await this.members()
    // everything missed, in order: what fits in the first message (older app versions can't read one over 1 MB), then
    // the rest one at a time. It used to stop at 2000 changes without saying so, and the rest never came.
    // An older app that needs the full copy puts it over anything that came after the first message, so it gets
    // everything in that message, as it always did (v: the app's side of this, 2 waits for the copy).
    const whole = since < snapSeq && Number(url.searchParams.get("v") ?? "1") < 2
    let size = 0, open = true
    const first: unknown[] = []
    const hello = () => pair[1].send(JSON.stringify({ t: "hello", role, you: d, seq: this.lastSeq(), snap: since < snapSeq ? snapSeq : 0, members, ops: first }))
    for (const r of this.sql.exec(`SELECT seq, sender, at, body FROM ops WHERE seq > ? ORDER BY seq`, from)) {
      const op = { seq: r.seq, from: r.sender, at: r.at, body: r.body }
      if (open && (whole || size + (r.body as string).length < 600_000)) { first.push(op); size += (r.body as string).length; continue }
      if (open) { open = false; hello() }
      pair[1].send(JSON.stringify({ t: "op", late: true, ...op }))
    }
    if (open) hello()
    this.broadcast(pair[1], { t: "join", d, n, c, role })
    return new Response(null, { status: 101, webSocket: pair[0] })
  }

  private broadcast(except: WebSocket | null, msg: unknown) {
    const s = JSON.stringify(msg)
    for (const w of this.state.getWebSockets()) if (w !== except) { try { w.send(s) } catch {} }
  }

  async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer) {
    if (typeof raw !== "string") return
    if (raw.length > 900_000) {
      // say so, or it would be sent again at every connection and never arrive
      const id = raw.match(/"id"\s*:\s*"([A-Za-z0-9-]{8,64})"/)?.[1]
      if (id) ws.send(JSON.stringify({ t: "nack", id, why: "big" }))
      return
    }
    let m: any; try { m = JSON.parse(raw) } catch { return }
    const me = ws.deserializeAttachment() as { d: string; n: string; c: string; role: string }
    switch (m.t) {
      case "op": {
        if (me.role === "view" || typeof m.body !== "string") { ws.send(JSON.stringify({ t: "nack", id: m.id, why: "view" })); return }
        const at = Date.now()
        this.sql.exec(`INSERT INTO ops (sender, at, body) VALUES (?, ?, ?)`, me.d, at, m.body)
        const seq = this.lastSeq()
        ws.send(JSON.stringify({ t: "ack", id: m.id, seq }))
        this.broadcast(ws, { t: "op", seq, from: me.d, at, body: m.body })
        return
      }
      // presence and the stroke being written: passed on, never kept
      case "pres": case "live": case "ping-all":
        if (typeof m.body === "string" && m.body.length < 60_000) this.broadcast(ws, { t: m.t, from: me.d, body: m.body })
        return
      case "ping": ws.send(JSON.stringify({ t: "pong" })); return
      case "kick": case "revoke": case "close": return this.admin(ws, me, m)
    }
  }
  private async admin(ws: WebSocket, me: { d: string; role: string }, m: any) {
    if (me.role !== "owner") return
    const t = (await this.state.storage.get<Record<string, string>>("tokens"))!
    if (m.t === "revoke" && (m.which === "edit" || m.which === "view")) {
      const fresh = rnd(24); t[m.which] = await sha(fresh)
      await this.state.storage.put("tokens", t)
      // a new link is a fresh start for the people who had the old one: only those given it can join
      const banned = (await this.state.storage.get<Record<string, string>>("banned")) ?? {}
      for (const d of Object.keys(banned)) if (banned[d] === m.which) delete banned[d]
      await this.state.storage.put("banned", banned)
      for (const w of this.state.getWebSockets()) { const a = w.deserializeAttachment() as any; if (a?.role === m.which) { try { w.close(4003, "Link turned off") } catch {} } }
      ws.send(JSON.stringify({ t: "token", which: m.which, token: fresh }))
    } else if (m.t === "kick" && typeof m.d === "string") {
      const mem = (await this.state.storage.get<Record<string, any>>("members")) ?? {}
      const banned = (await this.state.storage.get<Record<string, string>>("banned")) ?? {}
      banned[m.d] = mem[m.d]?.role ?? "edit"; await this.state.storage.put("banned", banned)
      for (const w of this.state.getWebSockets()) { const a = w.deserializeAttachment() as any; if (a?.d === m.d) { try { w.close(4004, "Removed") } catch {} } }
      delete mem[m.d]; await this.state.storage.put("members", mem)
    } else if (m.t === "close") {
      for (const w of this.state.getWebSockets()) { try { w.close(4005, "Sharing stopped") } catch {} }
      await this.state.storage.deleteAll()
    }
  }
  async webSocketClose(ws: WebSocket, code: number, reason: string) {
    const me = ws.deserializeAttachment() as any
    try { ws.close(code, reason) } catch {}
    if (me?.d) this.broadcast(ws, { t: "leave", d: me.d })
  }

  // the latest full copy, in parts (a request body can be big; one stored value can't)
  private async putSnap(req: Request, url: URL, role: string): Promise<Response> {
    if (role === "view") return new Response("View only", { status: 403, headers: CORS })
    const seq = Number(url.searchParams.get("seq") ?? "0") || 0
    const buf = new Uint8Array(await req.arrayBuffer())
    if (buf.length > 90_000_000) return new Response("Too big", { status: 413, headers: CORS })
    const old = (this.sql.exec(`SELECT seq FROM snap WHERE part = 0`).toArray()[0]?.seq as number | undefined) ?? 0
    if (seq < old) return Response.json({ ok: false, seq: old }, { headers: CORS })
    const P = 1_000_000, parts = Math.max(1, Math.ceil(buf.length / P))
    this.sql.exec(`DELETE FROM snap`)
    for (let i = 0; i < parts; i++) this.sql.exec(`INSERT INTO snap (part, parts, seq, data) VALUES (?, ?, ?, ?)`, i, parts, seq, buf.slice(i * P, (i + 1) * P))
    // changes the copy already holds aren't needed to catch up any more (the newest few stay for the activity list)
    this.sql.exec(`DELETE FROM ops WHERE seq <= ? AND seq < (SELECT MAX(seq) FROM ops) - 300`, seq)
    return Response.json({ ok: true, seq }, { headers: CORS })
  }
  private getSnap(): Response {
    const h = this.sql.exec(`SELECT parts, seq FROM snap WHERE part = 0`).toArray()[0]
    if (!h) return new Response("No copy yet", { status: 404, headers: CORS })
    // a part at a time: a big notebook twice in memory was more than the server has. A newer copy saved meanwhile
    // would mix with this one, so then it's cut off (and asked for again).
    const sql = this.sql, n = h.parts as number, seq = h.seq as number
    let i = 0
    const body = new ReadableStream<Uint8Array>({
      pull(c) {
        if (i >= n) { c.close(); return }
        const r = sql.exec(`SELECT seq, parts, data FROM snap WHERE part = ?`, i).toArray()[0]
        if (!r || r.seq !== seq || r.parts !== n) { c.error(new Error("changed")); return }
        i++; c.enqueue(new Uint8Array(r.data as ArrayBuffer))
      },
    })
    return new Response(body, { headers: { "Content-Type": "application/octet-stream", "X-Seq": String(seq), ...CORS } })
  }
  private async putBlob(req: Request, url: URL, role: string, name: string): Promise<Response> {
    if (role === "view") return new Response("View only", { status: 403, headers: CORS })
    const p = Number(url.searchParams.get("p") ?? "0") || 0, n = Number(url.searchParams.get("n") ?? "1") || 1
    const buf = new Uint8Array(await req.arrayBuffer())
    if (buf.length > 1_050_000 || p < 0 || p >= n || n > 200) return new Response("Bad part", { status: 400, headers: CORS })
    this.sql.exec(`INSERT OR REPLACE INTO blobs (name, part, parts, data) VALUES (?, ?, ?, ?)`, name, p, n, buf)
    return Response.json({ ok: true }, { headers: CORS })
  }
  private getBlob(name: string, url: URL): Response {
    const p = Number(url.searchParams.get("p") ?? "0") || 0
    const r = this.sql.exec(`SELECT parts, data FROM blobs WHERE name = ? AND part = ?`, name, p).toArray()[0]
    if (!r) return new Response("Not found", { status: 404, headers: CORS })
    return new Response(new Uint8Array(r.data as ArrayBuffer), { headers: { "Content-Type": "application/octet-stream", "X-Parts": String(r.parts), ...CORS } })
  }
}

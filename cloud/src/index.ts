/**
 * Superior Notes connector: a remote MCP server for Claude, relayed to the iPad.
 *
 *   Claude (phone, web, desktop) ──HTTPS──▶  /mcp/<key>   ─┐
 *                                                          ├─ one Durable Object per key ("Hub")
 *   Superior Notes on the iPad  ──WebSocket──▶ /ipad/<key> ─┘
 *
 * The iPad keeps a WebSocket open while the app is on screen and sends its tool list when it connects.
 * Claude's tool calls are forwarded to the iPad, which runs them on the real notebooks and answers.
 * The key is a long random secret made by the app; anyone without it gets nothing.
 *
 * Files: POST bytes to /up/<key>?name=…&folder=… and they're imported into the app (the iPad fetches
 * them from /dl/<key>/<id>). Exports (?dir=out) get a link of their own, /f/<token>: it opens that one file and
 * nothing else, so it's safe to pass on (the key in a link would hand over every notebook). Files are deleted
 * after an hour.
 *
 * Problem reports (from any copy of the app, any tester): POST /report with JSON { text, state, shot (base64
 * JPEG) }. They're kept in one shared store (the newest 300). Only the owner reads them:
 *   POST   /reports/<key>/claim      the first key to claim the store owns it (the owner's connector key)
 *   GET    /reports/<key>            all reports, newest first (no screenshots)
 *   GET    /reports/<key>/<id>/shot  a report's screenshot (JPEG)
 *   GET    /reports/<key>/<id>/profile  a performance recording (text)
 *   DELETE /reports/<key>/<id>       remove one
 */
import { Room, roomRoute } from "./room"
export { Room }
export interface Env { HUB: DurableObjectNamespace; ROOM: DurableObjectNamespace }

const FILE = /^\/f\/([A-Za-z0-9_-]{32,64})\/?$/
const KEY = /^\/(mcp|ipad|up|dl)\/([A-Za-z0-9_-]{24,64})(?:\/([A-Za-z0-9-]{8,64}))?\/?$/

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url)
    // shared notebooks and folders
    const r = roomRoute(req, env)
    if (r) return r
    if (url.pathname === "/report" || url.pathname.startsWith("/reports/")) return env.HUB.get(env.HUB.idFromName("__reports__")).fetch(req)
    // one exported file, by its own link (each is kept in a store of its own)
    const f = url.pathname.match(FILE)
    if (f) return env.HUB.get(env.HUB.idFromName(`file:${f[1]}`)).fetch(new Request(`${url.origin}/_file`, { method: req.method === "OPTIONS" ? "OPTIONS" : "GET" }))
    const m = url.pathname.match(KEY)
    if (!m) return new Response("Superior Notes connector. Add /mcp/<your key> in Claude.", { status: 404 })
    return env.HUB.get(env.HUB.idFromName(m[2])).fetch(req)
  },
}

type Pending = { resolve: (v: unknown) => void; timer: ReturnType<typeof setTimeout> }
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "GET, POST, DELETE, OPTIONS", "Access-Control-Expose-Headers": "Mcp-Session-Id" }

export class Hub {
  private pending = new Map<string, Pending>()
  private sent = new Map<string, number[]>()       // reports per address in the last hour
  constructor(private state: DurableObjectState, private env: Env) {}
  /** The iPad's live connection: the newest one still open. (Right after a reconnect the old one can still be listed
   *  while it closes, and sending to it fails.) */
  private live(): WebSocket | undefined {
    const at = (w: WebSocket) => { try { return Number((w.deserializeAttachment() as any)?.at) || 0 } catch { return 0 } }
    return this.state.getWebSockets().filter(w => w.readyState === 1).sort((a, b) => at(b) - at(a))[0]
  }

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url)
    if (url.pathname === "/report" || url.pathname.startsWith("/reports/")) return this.reports(req, url)
    if (url.pathname === "/_file") return this.file(req, url)       // only this worker can ask for this path
    const [, kind, key, fid] = url.pathname.match(KEY) ?? []
    if (kind === "ipad") return this.ipad(req)
    if (kind === "up") return this.upload(req, url, key)
    if (kind === "dl") return this.download(req, fid)
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
    if (req.method === "DELETE") return new Response(null, { status: 204, headers: CORS })
    if (req.method === "GET") return new Response("Method Not Allowed", { status: 405, headers: CORS })   // no server-sent stream
    let body: any
    try { body = await req.json() } catch { return this.json(err(null, -32700, "Parse error")) }
    const batch = Array.isArray(body) ? body : [body]
    const out: unknown[] = []
    const up = `${url.origin}/up/${key}`
    for (const m of batch) { const r = await this.handle(m, up); if (r) out.push(r) }
    if (!out.length) return new Response(null, { status: 202, headers: CORS })
    return this.json(Array.isArray(body) ? out : out[0])
  }

  private json(v: unknown): Response {
    return new Response(JSON.stringify(v), { headers: { "Content-Type": "application/json", "Mcp-Session-Id": "superior-notes", ...CORS } })
  }

  private async handle(m: any, up = ""): Promise<unknown | null> {
    if (!m || m.id === undefined || m.id === null) return null          // notifications need no answer
    switch (m.method) {
      case "initialize": {
        // the app sends its own guide with its tools (it knows what it can do); this is the fallback
        const guide = (await this.state.storage.get<string>("guide")) ??
          "Tools for the user's Superior Notes iPad app: read, search, organize and write on handwritten notebooks. " +
          "Pages are 800 units wide (about 1035 tall); x grows right, y grows down. Start with get_state or list_notebooks, read a page " +
          "before writing on it, and put new writing in empty space. The app must be open on the iPad."
        return ok(m.id, {
          protocolVersion: m.params?.protocolVersion ?? "2025-06-18",
          capabilities: { tools: { listChanged: false } },
          serverInfo: { name: "superior-notes", version: "2.0.0" },
          instructions: guide + "\n\n" +
            `To put a PDF or picture you have as a file into the app, don't paste it as base64: POST the raw bytes to ${up}?name=<name>&folder=<folder> ` +
            "(for example curl --data-binary @file.pdf). It's imported right away.",
        })
      }
      case "ping": return ok(m.id, {})
      case "tools/list": {
        const tools = ((await this.state.storage.get<any[]>("tools")) ?? []).map(t => t?.name === "import_file" && up
          ? { ...t, description: `${t.description} Have the file itself (an upload, a file in your sandbox)? POST its raw bytes to ${up}?name=<name>&folder=<folder> instead, e.g. curl --data-binary @file.pdf "${up}?name=HW%201&folder=ES201".` }
          : t)
        return ok(m.id, { tools })
      }
      case "tools/call": return ok(m.id, await this.call(m.params?.name, m.params?.arguments ?? {}))
      case "resources/list": return ok(m.id, { resources: [] })
      case "prompts/list": return ok(m.id, { prompts: [] })
      default: return err(m.id, -32601, "Method not found")
    }
  }

  private async call(name: string, args: unknown): Promise<unknown> {
    const ws = this.live()
    if (!ws) return { isError: true, content: [{ type: "text", text: "Superior Notes isn't open on the iPad right now (it connects while the app is on screen). Ask the user to open it, then try again. Nothing was changed." }] }
    const id = crypto.randomUUID()
    const answer = new Promise(resolve => {
      const timer = setTimeout(() => { this.pending.delete(id); resolve({ isError: true, content: [{ type: "text", text: "The iPad didn't answer in time (is the app still on screen?). The change may or may not have happened: check with get_state or read_page before trying again." }] }) }, 55_000)
      this.pending.set(id, { resolve, timer })
    })
    try { ws.send(JSON.stringify({ id, name, args })) } catch {
      const p = this.pending.get(id); this.pending.delete(id)
      if (p) { clearTimeout(p.timer); p.resolve({ isError: true, content: [{ type: "text", text: "The iPad is reconnecting. Nothing was changed: try again in a few seconds." }] }) }
    }
    return answer
  }

  // MARK: problem reports
  private static REP = /^\/reports\/([A-Za-z0-9_-]{24,64})(?:\/(claim)|\/([a-z0-9-]{6,40})(?:\/(shot|profile))?)?\/?$/
  private static RCH = 400 * 1024
  private async reports(req: Request, url: URL): Promise<Response> {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
    const st = this.state.storage
    if (url.pathname === "/report") {
      if (req.method !== "POST") return new Response("POST a report here", { status: 405, headers: CORS })
      // anyone can send one, and only the newest 300 are kept: a flood from one place mustn't push the real ones out
      const who = req.headers.get("cf-connecting-ip") ?? "?", now = Date.now()
      const sent = (this.sent.get(who) ?? []).filter(t => now - t < 3600_000)
      if (sent.length >= 20) return new Response("Too many reports. Try again later.", { status: 429, headers: CORS })
      if (this.sent.size > 5000) this.sent.clear()
      this.sent.set(who, [...sent, now])
      const raw = await req.text()
      if (raw.length > 4 * 1024 * 1024) return new Response("Too big", { status: 413, headers: CORS })
      let b: any
      try { b = JSON.parse(raw) } catch { return new Response("Bad JSON", { status: 400, headers: CORS }) }
      const id = `${Date.now().toString(36)}-${crypto.randomUUID().slice(0, 8)}`
      const state: Record<string, string> = {}
      for (const [k, v] of Object.entries(b?.state ?? {}).slice(0, 60)) state[String(k).slice(0, 60)] = String(v).slice(0, 2000)
      let n = 0
      if (typeof b?.shot === "string" && b.shot.length < 3 * 1024 * 1024) {
        try {
          const bytes = Uint8Array.from(atob(b.shot), c => c.charCodeAt(0))
          n = Math.ceil(bytes.length / Hub.RCH)
          const puts: Record<string, unknown> = {}
          for (let i = 0; i < n; i++) puts[`rs:${id}:${i}`] = bytes.slice(i * Hub.RCH, (i + 1) * Hub.RCH)
          await st.put(puts)
        } catch { n = 0 }
      }
      // a performance recording (Report → Record 1 minute): plain text, kept in parts
      let prof = 0
      if (typeof b?.profile === "string" && b.profile.length > 0) {
        const p = b.profile.slice(0, 3_200_000)
        prof = Math.ceil(p.length / Hub.RCH)
        const puts: Record<string, unknown> = {}
        for (let i = 0; i < prof; i++) puts[`rp:${id}:${i}`] = p.slice(i * Hub.RCH, (i + 1) * Hub.RCH)
        await st.put(puts)
      }
      await st.put(`r:${id}`, { id, at: Date.now(), text: String(b?.text ?? "").slice(0, 8000), state, shot: n, profile: prof })
      // keep the newest 300
      const all = [...(await st.list({ prefix: "r:" })).keys()]
      if (all.length > 300) {
        for (const k of all.slice(0, all.length - 300)) {
          const old = (await st.get<any>(k))
          const del = [k]; for (let i = 0; i < (old?.shot ?? 0); i++) del.push(`rs:${old.id}:${i}`)
          for (let i = 0; i < (old?.profile ?? 0); i++) del.push(`rp:${old.id}:${i}`)
          await st.delete(del)
        }
      }
      return this.json({ ok: true, id })
    }
    const m = url.pathname.match(Hub.REP)
    if (!m) return new Response("Not found", { status: 404, headers: CORS })
    const [, key, claim, rid, shot] = m
    const owner = await st.get<string>("owner")
    if (claim) {
      if (req.method !== "POST") return new Response("POST to claim", { status: 405, headers: CORS })
      if (!owner) { await st.put("owner", key); return this.json({ ok: true, owner: true }) }
      return owner === key ? this.json({ ok: true, owner: true }) : new Response("Forbidden", { status: 403, headers: CORS })
    }
    if (!owner || owner !== key) return new Response("Forbidden", { status: 403, headers: CORS })
    if (rid && req.method === "DELETE") {
      const r = await st.get<any>(`r:${rid}`)
      const del = [`r:${rid}`]; for (let i = 0; i < (r?.shot ?? 0); i++) del.push(`rs:${rid}:${i}`)
      for (let i = 0; i < (r?.profile ?? 0); i++) del.push(`rp:${rid}:${i}`)
      await st.delete(del)
      return new Response(null, { status: 204, headers: CORS })
    }
    if (rid && shot === "profile") {
      const r = await st.get<any>(`r:${rid}`)
      if (!r?.profile) return new Response("No recording", { status: 404, headers: CORS })
      let out = ""
      for (let i = 0; i < r.profile; i++) out += (await st.get<string>(`rp:${rid}:${i}`)) ?? ""
      return new Response(out, { headers: { "Content-Type": "text/plain; charset=utf-8", ...CORS } })
    }
    if (rid && shot) {
      const r = await st.get<any>(`r:${rid}`)
      if (!r?.shot) return new Response("No screenshot", { status: 404, headers: CORS })
      const parts: Uint8Array[] = []
      for (let i = 0; i < r.shot; i++) { const c = await st.get<Uint8Array>(`rs:${rid}:${i}`); if (c) parts.push(new Uint8Array(c)) }
      const out = new Uint8Array(parts.reduce((a, p) => a + p.length, 0)); let o = 0
      for (const p of parts) { out.set(p, o); o += p.length }
      return new Response(out, { headers: { "Content-Type": "image/jpeg", ...CORS } })
    }
    if (rid) return this.json((await st.get(`r:${rid}`)) ?? null)
    const list = [...(await st.list({ prefix: "r:" })).values()].reverse()
    return this.json(list)
  }

  // MARK: one exported file (its own store, named by its link)
  private async file(req: Request, url: URL): Promise<Response> {
    if (req.method === "PUT") {
      const body = new Uint8Array(await req.arrayBuffer())
      await this.store("one", body, { name: url.searchParams.get("name") || "Export", type: req.headers.get("Content-Type") || "", dir: "out" })
      return new Response("ok")
    }
    return this.download(req, "one")
  }
  private async store(id: string, buf: Uint8Array, m: { name: string; type: string; dir: string }) {
    const n = Math.ceil(buf.length / Hub.CH)
    const puts: Record<string, unknown> = { [`m:${id}`]: { ...m, n, size: buf.length, at: Date.now() } }
    for (let i = 0; i < n; i++) puts[`f:${id}:${i}`] = buf.slice(i * Hub.CH, (i + 1) * Hub.CH)
    const keys = Object.keys(puts)
    for (let i = 0; i < keys.length; i += 100) await this.state.storage.put(Object.fromEntries(keys.slice(i, i + 100).map(k => [k, puts[k]])))
    if (!(await this.state.storage.getAlarm())) await this.state.storage.setAlarm(Date.now() + 3600_000)
  }

  // MARK: files
  private static CH = 512 * 1024
  private async upload(req: Request, url: URL, key: string): Promise<Response> {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
    if (req.method !== "POST" && req.method !== "PUT") return new Response(`POST a PDF or picture here: ${url.origin}/up/${key}?name=<name>&folder=<folder>`, { status: 405, headers: CORS })
    const buf = new Uint8Array(await req.arrayBuffer())
    if (!buf.length) return this.json({ error: "Empty body: send the file's bytes (curl --data-binary @file.pdf)." })
    if (buf.length > 40 * 1024 * 1024) return new Response("Too big (40 MB max)", { status: 413, headers: CORS })
    const q = url.searchParams, id = crypto.randomUUID()
    const name = q.get("name") || "Imported", folder = q.get("folder") || "", dir = q.get("dir") === "out" ? "out" : "in"
    const type = req.headers.get("Content-Type") || ""
    if (dir === "out") {
      const tok = [...crypto.getRandomValues(new Uint8Array(24))].map(b => b.toString(16).padStart(2, "0")).join("")
      await this.env.HUB.get(this.env.HUB.idFromName(`file:${tok}`)).fetch(new Request(`${url.origin}/_file?name=${encodeURIComponent(name)}`, { method: "PUT", body: buf, headers: { "Content-Type": type } }))
      return this.json({ link: `${url.origin}/f/${tok}`, size: buf.length })
    }
    await this.store(id, buf, { name, type, dir })
    const link = `${url.origin}/dl/${key}/${id}`
    if (q.get("import") !== "0") {
      if (!this.live()) return this.json({ link, imported: false, note: "Superior Notes isn't open on the iPad; call import_file with this url once it is." })
      const r: any = await this.call("import_file", { name, url: link, ...(folder ? { folder } : {}), ...(q.get("open") === "1" ? { open: true } : {}) })
      return this.json({ link, imported: !r?.isError, result: r?.content?.[0]?.text ?? "" })
    }
    return this.json({ link, size: buf.length })
  }

  private async download(req: Request, id?: string): Promise<Response> {
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
    const meta = id ? await this.state.storage.get<any>(`m:${id}`) : undefined
    if (!meta) return new Response("Gone (links last an hour)", { status: 404, headers: CORS })
    const parts = await this.state.storage.get<Uint8Array>(Array.from({ length: meta.n }, (_, i) => `f:${id}:${i}`))
    const out = new Uint8Array(meta.size); let o = 0
    for (let i = 0; i < meta.n; i++) { const c = parts.get(`f:${id}:${i}`); if (c) { out.set(new Uint8Array(c), o); o += c.byteLength } }
    const type = meta.type || (out[0] === 0x25 && out[1] === 0x50 ? "application/pdf" : "application/octet-stream")
    const file = String(meta.name).replace(/[^\w .()-]/g, "_") + (type.includes("pdf") && !/\.pdf$/i.test(meta.name) ? ".pdf" : "")
    return new Response(out, { headers: { "Content-Type": type, "Content-Disposition": `inline; filename="${file}"`, ...CORS } })
  }

  async alarm() {
    const metas = await this.state.storage.list<any>({ prefix: "m:" })
    let left = false
    for (const [k, m] of metas) {
      if (Date.now() - m.at < 3600_000) { left = true; continue }
      const id = k.slice(2)
      await this.state.storage.delete([k, ...Array.from({ length: m.n }, (_, i) => `f:${id}:${i}`)])
    }
    if (left) await this.state.storage.setAlarm(Date.now() + 600_000)
  }

  private ipad(req: Request): Response {
    if (req.headers.get("Upgrade") !== "websocket") return new Response("Expected a WebSocket", { status: 426 })
    for (const old of this.state.getWebSockets()) { try { old.close(1000, "Replaced by a new connection") } catch {} }
    const pair = new WebSocketPair()
    this.state.acceptWebSocket(pair[1])
    pair[1].serializeAttachment({ at: Date.now() })
    return new Response(null, { status: 101, webSocket: pair[0] })
  }

  async webSocketMessage(_ws: WebSocket, msg: string | ArrayBuffer) {
    let d: any
    try { d = JSON.parse(typeof msg === "string" ? msg : new TextDecoder().decode(msg)) } catch { return }
    if (d.type === "hello" && Array.isArray(d.tools)) {
      await this.state.storage.put("tools", d.tools)
      if (typeof d.guide === "string" && d.guide.length < 60000) await this.state.storage.put("guide", d.guide)
      return
    }
    if (d.type === "ping") { _ws.send(JSON.stringify({ type: "pong" })); return }
    const p = d.id && this.pending.get(d.id)
    if (p) { clearTimeout(p.timer); this.pending.delete(d.id); p.resolve(d.result) }
  }
  async webSocketClose(ws: WebSocket, code: number, reason: string) { try { ws.close(code, reason) } catch {} }
  async webSocketError(_ws: WebSocket) {}
}

function ok(id: unknown, result: unknown) { return { jsonrpc: "2.0", id, result } }
function err(id: unknown, code: number, message: string) { return { jsonrpc: "2.0", id, error: { code, message } } }

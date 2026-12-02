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
 */
export interface Env { HUB: DurableObjectNamespace }

const KEY = /^\/(mcp|ipad)\/([A-Za-z0-9_-]{24,64})\/?$/

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url)
    const m = url.pathname.match(KEY)
    if (!m) return new Response("Superior Notes connector. Add /mcp/<your key> in Claude.", { status: 404 })
    return env.HUB.get(env.HUB.idFromName(m[2])).fetch(req)
  },
}

type Pending = { resolve: (v: unknown) => void; timer: ReturnType<typeof setTimeout> }
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*", "Access-Control-Allow-Methods": "GET, POST, DELETE, OPTIONS", "Access-Control-Expose-Headers": "Mcp-Session-Id" }

export class Hub {
  private pending = new Map<string, Pending>()
  constructor(private state: DurableObjectState, _env: Env) {}

  async fetch(req: Request): Promise<Response> {
    const kind = new URL(req.url).pathname.split("/")[1]
    if (kind === "ipad") return this.ipad(req)
    if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: CORS })
    if (req.method === "DELETE") return new Response(null, { status: 204, headers: CORS })
    if (req.method === "GET") return new Response("Method Not Allowed", { status: 405, headers: CORS })   // no server-sent stream
    let body: any
    try { body = await req.json() } catch { return this.json(err(null, -32700, "Parse error")) }
    const batch = Array.isArray(body) ? body : [body]
    const out: unknown[] = []
    for (const m of batch) { const r = await this.handle(m); if (r) out.push(r) }
    if (!out.length) return new Response(null, { status: 202, headers: CORS })
    return this.json(Array.isArray(body) ? out : out[0])
  }

  private json(v: unknown): Response {
    return new Response(JSON.stringify(v), { headers: { "Content-Type": "application/json", "Mcp-Session-Id": "superior-notes", ...CORS } })
  }

  private async handle(m: any): Promise<unknown | null> {
    if (!m || m.id === undefined || m.id === null) return null          // notifications need no answer
    switch (m.method) {
      case "initialize":
        return ok(m.id, {
          protocolVersion: m.params?.protocolVersion ?? "2025-06-18",
          capabilities: { tools: { listChanged: false } },
          serverInfo: { name: "superior-notes", version: "1.0.0" },
          instructions: "Tools for the user's Superior Notes iPad app: read, search, organize and write on handwritten notebooks. " +
            "Pages are 800 units wide (about 1035 tall); x grows right, y grows down. Start with list_notebooks or search, read a page " +
            "before writing on it, and put new writing in empty space. The app must be open on the iPad.",
        })
      case "ping": return ok(m.id, {})
      case "tools/list": return ok(m.id, { tools: (await this.state.storage.get<unknown[]>("tools")) ?? [] })
      case "tools/call": return ok(m.id, await this.call(m.params?.name, m.params?.arguments ?? {}))
      case "resources/list": return ok(m.id, { resources: [] })
      case "prompts/list": return ok(m.id, { prompts: [] })
      default: return err(m.id, -32601, "Method not found")
    }
  }

  private async call(name: string, args: unknown): Promise<unknown> {
    const ws = this.state.getWebSockets()[0]
    if (!ws) return { isError: true, content: [{ type: "text", text: "Superior Notes isn't open on the iPad right now. Open the app and keep it on screen, then try again." }] }
    const id = crypto.randomUUID()
    const answer = new Promise(resolve => {
      const timer = setTimeout(() => { this.pending.delete(id); resolve({ isError: true, content: [{ type: "text", text: "The iPad didn't answer in time (is the app still on screen?)." }] }) }, 55_000)
      this.pending.set(id, { resolve, timer })
    })
    ws.send(JSON.stringify({ id, name, args }))
    return answer
  }

  private ipad(req: Request): Response {
    if (req.headers.get("Upgrade") !== "websocket") return new Response("Expected a WebSocket", { status: 426 })
    for (const old of this.state.getWebSockets()) { try { old.close(1000, "Replaced by a new connection") } catch {} }
    const pair = new WebSocketPair()
    this.state.acceptWebSocket(pair[1])
    return new Response(null, { status: 101, webSocket: pair[0] })
  }

  async webSocketMessage(_ws: WebSocket, msg: string | ArrayBuffer) {
    let d: any
    try { d = JSON.parse(typeof msg === "string" ? msg : new TextDecoder().decode(msg)) } catch { return }
    if (d.type === "hello" && Array.isArray(d.tools)) { await this.state.storage.put("tools", d.tools); return }
    if (d.type === "ping") { _ws.send(JSON.stringify({ type: "pong" })); return }
    const p = d.id && this.pending.get(d.id)
    if (p) { clearTimeout(p.timer); this.pending.delete(d.id); p.resolve(d.result) }
  }
  async webSocketClose(ws: WebSocket, code: number, reason: string) { try { ws.close(code, reason) } catch {} }
  async webSocketError(_ws: WebSocket) {}
}

function ok(id: unknown, result: unknown) { return { jsonrpc: "2.0", id, result } }
function err(id: unknown, code: number, message: string) { return { jsonrpc: "2.0", id, error: { code, message } } }

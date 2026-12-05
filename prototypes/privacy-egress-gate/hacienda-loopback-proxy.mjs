import http from "node:http"

const state = { requests: 0, paths: [], shapes: [] }
const shape = (body, path) => {
  const messages = Array.isArray(body?.messages) ? body.messages : []
  const blocks = messages.flatMap((message) => Array.isArray(message?.content) ? message.content : [])
  return {
    path,
    rootKeys: body && typeof body === "object" && !Array.isArray(body) ? Object.keys(body).sort() : [],
    messageCount: messages.length,
    messageKeys: [...new Set(messages.flatMap((message) => message && typeof message === "object" ? Object.keys(message) : []))].sort(),
    roles: [...new Set(messages.map((message) => message?.role).filter((value) => typeof value === "string"))].sort(),
    contentKinds: [...new Set(blocks.map((block) => block?.type ?? typeof block))].sort(),
    contentBlockKeys: [...new Set(blocks.flatMap((block) => block && typeof block === "object" ? Object.keys(block) : []))].sort(),
    systemKinds: Array.isArray(body?.system) ? [...new Set(body.system.map((block) => block?.type ?? typeof block))].sort() : typeof body?.system,
  }
}

http.createServer(async (req, res) => {
  if (req.url === "/__probe/audit") {
    return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(state))
  }
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  const body = Buffer.concat(chunks)
  state.paths.push({ method: req.method, path: req.url })
  if (req.method === "POST" && req.url?.split("?", 1)[0].endsWith("/messages")) {
    state.requests++
    try { state.shapes.push(shape(JSON.parse(body.toString()), req.url)) } catch { state.shapes.push({ path: req.url, invalid_json: true }) }
  }
  const upstream = http.request({ hostname: "127.0.0.1", port: 18787, method: req.method, path: req.url, headers: req.headers }, (response) => {
    res.writeHead(response.statusCode || 502, response.headers)
    response.pipe(res)
  })
  upstream.on("error", () => res.writeHead(502).end("local gateway unavailable"))
  upstream.end(body)
}).listen(18788, "0.0.0.0")

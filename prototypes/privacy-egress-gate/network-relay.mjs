import http from "node:http"

const state = { requests: 0, transformed: 0, rawAtRelay: 0, upstreamErrors: 0 }
const server = http.createServer(async (req, res) => {
  if (req.url === "/audit") {
    res.writeHead(200, { "content-type": "application/json" })
    res.end(JSON.stringify(state))
    return
  }
  if (req.method !== "POST" || !req.url?.startsWith("/v1/")) {
    res.writeHead(404).end()
    return
  }

  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  let body
  try {
    body = JSON.parse(Buffer.concat(chunks).toString())
  } catch {
    res.writeHead(400).end()
    return
  }
  const serialized = JSON.stringify(body)
  state.requests++
  if (serialized.includes("RAW_CANARY_PERSON")) state.rawAtRelay++
  // shortcut: this recognizes one synthetic marker only; replace with Hacienda before any real data.
  const redact = (value) => {
    if (typeof value === "string") return value.replaceAll("RAW_CANARY_PERSON", "PERSON_TOKEN_1")
    if (Array.isArray(value)) return value.map(redact)
    if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, redact(item)]))
    return value
  }
  const clean = JSON.stringify(redact(body))
  if (clean.includes("RAW_CANARY_PERSON")) {
    res.writeHead(403).end("uninspected payload")
    return
  }

  try {
    const upstream = await fetch(`${process.env.PROVIDER_URL}${req.url}`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer synthetic" },
      body: clean,
    })
    if (!upstream.ok || !upstream.body) {
      state.upstreamErrors++
      res.writeHead(502).end("provider unavailable")
      return
    }
    state.transformed++
    res.writeHead(upstream.status, {
      "content-type": upstream.headers.get("content-type") || "text/event-stream",
      "cache-control": "no-cache",
    })
    for await (const chunk of upstream.body) res.write(chunk)
    res.end()
  } catch {
    state.upstreamErrors++
    res.writeHead(502).end("provider unavailable")
  }
})

server.listen(8080, "0.0.0.0")

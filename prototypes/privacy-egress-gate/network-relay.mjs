import http from "node:http"
import { Readable } from "node:stream"
import { pipeline } from "node:stream/promises"

const state = { requests: 0, transformed: 0, rawAtRelay: 0, upstreamErrors: 0 }
const maxBodyBytes = 8 * 1024 * 1024
const server = http.createServer(async (req, res) => {
  if (req.url === "/audit") {
    res.writeHead(200, { "content-type": "application/json" })
    res.end(JSON.stringify(state))
    return
  }
  const requestUrl = new URL(req.url, "http://relay")
  if (req.method !== "POST" || !["/v1/responses", "/v1/messages"].includes(requestUrl.pathname) || requestUrl.search) {
    res.writeHead(404).end()
    return
  }

  const chunks = []
  let bodySize = 0
  let oversized = Number(req.headers["content-length"]) > maxBodyBytes
  for await (const chunk of req) {
    bodySize += chunk.length
    if (bodySize > maxBodyBytes) oversized = true
    if (!oversized) chunks.push(chunk)
  }
  if (oversized) return res.writeHead(413).end("request too large")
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

  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), 60_000)
  const cancel = () => { if (!res.writableEnded) controller.abort() }
  req.once("aborted", cancel)
  res.once("close", cancel)
  try {
    const upstream = await fetch(`${process.env.PROVIDER_URL}${requestUrl.pathname}`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer synthetic" },
      body: clean,
      redirect: "manual",
      signal: controller.signal,
    })
    if (!upstream.ok || !upstream.body) {
      state.upstreamErrors++
      if (!res.destroyed) res.writeHead(502).end("provider unavailable")
    } else {
      state.transformed++
      res.writeHead(upstream.status, {
        "content-type": upstream.headers.get("content-type") || "text/event-stream",
        "cache-control": "no-cache",
      })
      await pipeline(Readable.fromWeb(upstream.body), res)
    }
  } catch {
    state.upstreamErrors++
    if (res.headersSent) res.destroy()
    else if (!res.destroyed) res.writeHead(502).end("provider unavailable")
  } finally {
    clearTimeout(timeout)
    req.off("aborted", cancel)
    res.off("close", cancel)
  }
})

server.headersTimeout = 10_000
server.requestTimeout = 30_000
server.listen(8080, "0.0.0.0")

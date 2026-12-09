import http from "node:http"
import { Readable } from "node:stream"
import { pipeline } from "node:stream/promises"

const raw = ["Jean Dupont", "jean.dupont@example.test", "+33 6 12 34 56 78"]
const rawLabels = ["person", "email", "phone"]
const state = { requests: 0, transformed: 0, rawAtRelay: 0, haciendaCalls: 0, haciendaEntities: 0, redactionErrors: 0, lastRedactionFailure: null, lastRemainingKinds: [], providerErrors: 0, busyRefusals: 0 }
const maxBodyBytes = 8 * 1024 * 1024
let activeRequests = 0
const containsRaw = (value) => raw.some((item) => value.includes(item))

const redactText = async (text, signal) => {
  if (!text.trim()) return text
  state.haciendaCalls++
  const response = await fetch(`${process.env.HACIENDA_URL}/v1/pii/redact`, {
    method: "POST",
    headers: { authorization: `Bearer ${process.env.HACIENDA_TOKEN}`, "content-type": "application/json" },
    body: JSON.stringify({ text }),
    redirect: "error",
    signal,
  })
  if (!response.ok) {
    const error = new Error("Hacienda refused redaction")
    error.code = `hacienda-http-${response.status}`
    throw error
  }
  const result = await response.json()
  if (typeof result.redacted_text !== "string") {
    const error = new Error("Hacienda response shape was invalid")
    error.code = "hacienda-response-shape"
    throw error
  }
  state.haciendaEntities += Number(result.entity_count) || 0
  state.lastRemainingKinds = rawLabels.filter((_, index) => result.redacted_text.includes(raw[index]))
  if (state.lastRemainingKinds.length > 0) {
    const error = new Error("Hacienda response retained a synthetic canary")
    error.code = "synthetic-canary-remained"
    throw error
  }
  return result.redacted_text
}

const redactValue = async (value, signal) => {
  if (typeof value === "string") return redactText(value, signal)
  if (Array.isArray(value)) {
    const sanitized = []
    for (const child of value) sanitized.push(await redactValue(child, signal))
    return sanitized
  }
  if (value && typeof value === "object") {
    const sanitized = Object.create(null)
    for (const [key, child] of Object.entries(value)) {
      if (await redactText(key, signal) !== key) throw Object.assign(new Error("personal-data-property-name"), { code: "personal-data-property-name" })
      sanitized[key] = await redactValue(child, signal)
    }
    return sanitized
  }
  return value
}

const server = http.createServer(async (req, res) => {
  if (req.url === "/audit") {
    res.writeHead(200, { "content-type": "application/json" })
    res.end(JSON.stringify(state))
    return
  }
  const requestUrl = new URL(req.url, "http://relay")
  if (req.method !== "POST" || requestUrl.pathname !== "/v1/chat/completions" || requestUrl.search) {
    res.writeHead(404).end()
    return
  }

  if (activeRequests >= 8) {
    state.busyRefusals++
    res.writeHead(503).end("redaction capacity unavailable")
    return
  }
  activeRequests++
  try {
  const chunks = []
  let bodySize = 0
  let oversized = Number(req.headers["content-length"]) > maxBodyBytes
  for await (const chunk of req) {
    bodySize += chunk.length
    if (bodySize > maxBodyBytes) oversized = true
    if (!oversized) chunks.push(chunk)
  }
  if (oversized) {
    res.writeHead(413).end("request too large")
    return
  }
  let body
  try {
    body = JSON.parse(Buffer.concat(chunks).toString())
  } catch {
    res.writeHead(400).end()
    return
  }
  state.requests++
  if (containsRaw(JSON.stringify(body))) state.rawAtRelay++
  if (!body || typeof body !== "object" || Array.isArray(body) || !Array.isArray(body.messages)) {
    res.writeHead(400).end()
    return
  }

  let clean
  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), 60_000)
  const cancel = () => { if (!res.writableEnded) controller.abort() }
  req.once("aborted", cancel)
  res.once("close", cancel)
  try {
    clean = JSON.stringify(await redactValue(body, controller.signal))
    if (containsRaw(clean)) throw new Error("raw marker remains in transformed body")
  } catch (error) {
    state.redactionErrors++
    state.lastRedactionFailure = typeof error.code === "string" ? error.code : ["AbortError", "TimeoutError"].includes(error.name) ? "hacienda-aborted" : "redaction-internal-error"
    clearTimeout(timeout)
    req.off("aborted", cancel)
    res.off("close", cancel)
    if (!res.destroyed) res.writeHead(502).end("local redaction unavailable")
    return
  }

  try {
    const upstream = await fetch(`${process.env.PROVIDER_URL}${req.url}`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer synthetic" },
      body: clean,
      redirect: "manual",
      signal: controller.signal,
    })
    if (!upstream.ok || !upstream.body) {
      state.providerErrors++
      res.writeHead(502).end("provider unavailable")
      return
    }
    state.transformed++
    res.writeHead(upstream.status, {
      "content-type": upstream.headers.get("content-type") || "text/event-stream",
      "cache-control": "no-cache",
    })
    await pipeline(Readable.fromWeb(upstream.body), res)
  } catch {
    state.providerErrors++
    if (res.headersSent) res.destroy()
    else if (!res.destroyed) res.writeHead(502).end("provider unavailable")
  } finally {
    clearTimeout(timeout)
    req.off("aborted", cancel)
    res.off("close", cancel)
  }
  } catch {
    if (res.headersSent) return res.destroy()
    return res.writeHead(502).end("relay unavailable")
  } finally {
    activeRequests--
  }
})

server.headersTimeout = 10_000
server.requestTimeout = 30_000
server.listen(8080, "0.0.0.0")

import http from "node:http"
import { Readable } from "node:stream"
import { pipeline } from "node:stream/promises"
import { randomUUID } from "node:crypto"

const raw = ["Jean Dupont", "jean.dupont@example.test", "+33 6 12 34 56 78"]
const rawLabels = ["person", "email", "phone"]
const state = { requests: 0, transformed: 0, rawAtRelay: 0, haciendaCalls: 0, redactionErrors: 0, lastRedactionFailure: null, unredactedCanaryFields: {}, haciendaStatuses: {}, unsupportedMedia: 0, providerErrors: 0, busyRefusals: 0, protocols: {}, authBearer: 0, accountId: 0, gatewayToken: 0 }
const maxBodyBytes = 8 * 1024 * 1024
const maxActiveRequests = 8
let activeRequests = 0
const containsRaw = (value) => raw.some((item) => value.includes(item))
function unredactedFields(value, path = "$", found = {}) {
  if (typeof value === "string") {
    for (const marker of raw) if (value.includes(marker)) found[path] = (found[path] || 0) + 1
  } else if (Array.isArray(value)) value.forEach((child, index) => unredactedFields(child, `${path}[${index}]`, found))
  else if (value && typeof value === "object") Object.entries(value).forEach(([key, child]) => unredactedFields(child, `${path}.${key}`, found))
  return found
}
const mediaKey = /^(?:image(?:s|_url|_detail)?|input_image|file(?:_id)?|input_file|audio|input_audio|video|input_video)$/i

function hasUnsupportedMedia(value) {
  if (Array.isArray(value)) return value.some(hasUnsupportedMedia)
  if (!value || typeof value !== "object") return false
  if (typeof value.type === "string" && /^(?:input_image|input_audio|input_video|input_file)$/i.test(value.type)) return true
  return Object.entries(value).some(([key, child]) => mediaKey.test(key) || hasUnsupportedMedia(child))
}

async function redact(value, signal) {
  const strings = []
  const collect = (item) => {
    if (typeof item === "string") strings.push(item)
    else if (Array.isArray(item)) item.forEach(collect)
    else if (item && typeof item === "object") Object.entries(item).forEach(([key, child]) => { strings.push(key); collect(child) })
  }
  collect(value)

  const redacted = [...strings]
  const batchChars = 1_200
  for (let start = 0; start < strings.length;) {
    if (!strings[start].trim()) { start++; continue }
    let end = start
    let chars = 0
    let words = 0
    while (end < strings.length && strings[end].trim()) {
      const nextWords = strings[end].trim().split(/\s+/).length
      if (end > start && (end - start >= 64 || chars + strings[end].length > batchChars || words + nextWords > 80)) break
      chars += strings[end].length
      words += nextWords
      end++
    }
    const id = randomUUID().replaceAll("-", "").slice(0, 12)
    const separatorPrefix = `\n__RUNE_REDACTION_${id}_`
    const separator = (index) => `${separatorPrefix}${index.toString(36)}__\n`
    const text = strings.slice(start, end).map((part, index) => {
      if (part.includes(separatorPrefix)) throw new Error("redaction-separator-collision")
      return `${separator(index)}${part}`
    }).join("") + separator(end - start)
    state.haciendaCalls++
    const response = await fetch(`${process.env.HACIENDA_URL}/v1/pii/redact`, {
      method: "POST",
      headers: { authorization: `Bearer ${process.env.HACIENDA_TOKEN}`, "content-type": "application/json" },
      body: JSON.stringify({ text }),
      redirect: "error",
      signal,
    })
    state.haciendaStatuses[response.status] = (state.haciendaStatuses[response.status] || 0) + 1
    if (!response.ok) throw new Error(`hacienda-refused-${response.status}`)
    const result = await response.json()
    if (typeof result.redacted_text !== "string") throw new Error("hacienda-invalid-result")
    let cursor = 0
    for (let index = 0; index < end - start; index++) {
      const marker = separator(index)
      if (!result.redacted_text.startsWith(marker, cursor)) throw new Error("hacienda-redaction-boundary-changed")
      cursor += marker.length
      const next = result.redacted_text.indexOf(separator(index + 1), cursor)
      if (next < cursor) throw new Error("hacienda-redaction-boundary-changed")
      const segment = result.redacted_text.slice(cursor, next)
      const retained = raw.findIndex((marker) => segment.includes(marker))
      if (retained === -1) redacted[start + index] = segment
      else {
        state.haciendaCalls++
        const retry = await fetch(`${process.env.HACIENDA_URL}/v1/pii/redact`, {
          method: "POST",
          headers: { authorization: `Bearer ${process.env.HACIENDA_TOKEN}`, "content-type": "application/json" },
          body: JSON.stringify({ text: strings[start + index] }),
          redirect: "error",
          signal,
        })
        state.haciendaStatuses[retry.status] = (state.haciendaStatuses[retry.status] || 0) + 1
        if (!retry.ok) throw new Error(`hacienda-refused-${retry.status}`)
        const retried = await retry.json()
        if (typeof retried.redacted_text !== "string") throw new Error("hacienda-invalid-result")
        const stillRetained = raw.findIndex((marker) => retried.redacted_text.includes(marker))
        if (stillRetained !== -1) throw new Error(`hacienda-retained-${rawLabels[stillRetained]}`)
        redacted[start + index] = retried.redacted_text
      }
      cursor = next
    }
    const finalMarker = separator(end - start)
    if (!result.redacted_text.startsWith(finalMarker, cursor) || cursor + finalMarker.length !== result.redacted_text.length) throw new Error("hacienda-redaction-boundary-changed")
    start = end
  }

  let index = 0
  const rebuild = (item) => {
    if (typeof item === "string") return redacted[index++]
    if (Array.isArray(item)) return item.map(rebuild)
    if (item && typeof item === "object") {
      const result = Object.create(null)
      for (const [key, child] of Object.entries(item)) {
        const safeKey = redacted[index++]
        if (safeKey !== key) throw new Error("personal-data-property-name")
        result[key] = rebuild(child)
      }
      return result
    }
    return item
  }
  return rebuild(value)
}

const server = http.createServer(async (req, res) => {
  const requestUrl = new URL(req.url, "http://relay")
  const path = requestUrl.pathname
  if (path === "/audit") return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(state))
  if (req.method === "GET" && path.endsWith("/models")) return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify({ data: [{ id: "claude-sonnet-5-5", type: "model", display_name: "Synthetic Sonnet" }] }))
  if (req.method !== "POST" || requestUrl.search || !["/v1/responses", "/v1/messages"].includes(path)) return res.writeHead(404).end()
  const protocol = path.endsWith("/responses") ? "responses" : "messages"
  if (activeRequests >= maxActiveRequests) {
    state.busyRefusals++
    return res.writeHead(503).end("relay capacity unavailable")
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
  if (oversized) return res.writeHead(413).end("request too large")
  let body
  try { body = JSON.parse(Buffer.concat(chunks).toString()) } catch { return res.writeHead(400).end() }
  state.requests++
  if (req.headers.authorization?.startsWith("Bearer ")) state.authBearer++
  if (req.headers["chatgpt-account-id"]) state.accountId++
  if (req.headers["x-hacienda-gateway-token"]) state.gatewayToken++
  state.protocols[protocol] = (state.protocols[protocol] || 0) + 1
  if (containsRaw(JSON.stringify(body))) state.rawAtRelay++
  if (hasUnsupportedMedia(body)) {
    state.unsupportedMedia++
    return res.writeHead(415).end("unsupported media blocked")
  }
  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), 60_000)
  const cancel = () => { if (!res.writableEnded) controller.abort() }
  req.once("aborted", cancel)
  res.once("close", cancel)
  let redacted
  try {
    redacted = await redact(body, controller.signal)
    const remaining = unredactedFields(redacted)
    if (Object.keys(remaining).length) {
      for (const [path, count] of Object.entries(remaining)) state.unredactedCanaryFields[path] = (state.unredactedCanaryFields[path] || 0) + count
      throw new Error("raw-marker-remains")
    }
  } catch (error) {
    state.redactionErrors++
    const reason = error instanceof Error ? error.message : ""
    state.lastRedactionFailure = error?.name === "AbortError" ? "redaction-aborted" : /^(?:hacienda-refused-\d{3}|hacienda-invalid-result|hacienda-retained-(?:person|email|phone)|hacienda-redaction-boundary-changed|redaction-separator-collision|personal-data-property-name|raw-marker-remains)$/.test(reason) ? reason : "redaction-internal-error"
    clearTimeout(timeout)
    req.off("aborted", cancel)
    res.off("close", cancel)
    if (res.destroyed) return
    res.writeHead(502).end("local redaction unavailable")
    return
  }

  try {
    const upstream = await fetch(`${process.env.PROVIDER_URL}${path}`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer synthetic" },
      body: JSON.stringify(redacted),
      redirect: "manual",
      signal: controller.signal,
    })
    if (!upstream.ok || !upstream.body) throw new Error("provider-refused")
    state.transformed++
    res.writeHead(upstream.status, {
      "content-type": upstream.headers.get("content-type") || "text/event-stream",
      "cache-control": "no-cache",
    })
    await pipeline(Readable.fromWeb(upstream.body), res)
    return
  } catch {
    state.providerErrors++
    if (res.headersSent) return res.destroy()
    return res.writeHead(502).end("provider unavailable")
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

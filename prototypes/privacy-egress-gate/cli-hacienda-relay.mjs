import http from "node:http"

const raw = ["Jean Dupont", "jean.dupont@example.test", "+33 6 12 34 56 78"]
const state = { requests: 0, transformed: 0, rawAtRelay: 0, haciendaCalls: 0, redactionErrors: 0, unredactedCanaryFields: {}, haciendaStatuses: {}, unsupportedMedia: 0, providerErrors: 0, protocols: {}, authBearer: 0, accountId: 0, gatewayToken: 0 }
const textFields = new Set(["input", "instructions", "content", "text", "input_text", "system", "system_prompt", "prompt", "messages", "output", "arguments", "command"])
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

async function redact(value, key = "") {
  if (typeof value === "string") {
    if (!textFields.has(key) || !value.trim()) return value
    state.haciendaCalls++
    const response = await fetch(`${process.env.HACIENDA_URL}/v1/pii/redact`, {
      method: "POST",
      headers: { authorization: `Bearer ${process.env.HACIENDA_TOKEN}`, "content-type": "application/json" },
      body: JSON.stringify({ text: value }),
      signal: AbortSignal.timeout(240_000),
    })
    state.haciendaStatuses[response.status] = (state.haciendaStatuses[response.status] || 0) + 1
    if (!response.ok) throw new Error(`hacienda-refused-${response.status}`)
    const result = await response.json()
    if (typeof result.redacted_text !== "string" || containsRaw(result.redacted_text)) throw new Error("hacienda-invalid-result")
    return result.redacted_text
  }
  if (Array.isArray(value)) return Promise.all(value.map((item) => redact(item, key)))
  if (value && typeof value === "object") {
    return Object.fromEntries(await Promise.all(Object.entries(value).map(async ([childKey, child]) => [childKey, await redact(child, childKey)])))
  }
  return value
}

http.createServer(async (req, res) => {
  const path = new URL(req.url, "http://relay").pathname
  if (path === "/audit") return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(state))
  if (req.method === "GET" && path.endsWith("/models")) return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify({ data: [{ id: "claude-sonnet-5-5", type: "model", display_name: "Synthetic Sonnet" }] }))
  if (req.method !== "POST" || !["/v1/responses", "/v1/messages"].some((endpoint) => path.endsWith(endpoint))) return res.writeHead(404).end()
  const protocol = path.endsWith("/responses") ? "responses" : "messages"
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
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
  try {
    const redacted = await redact(body)
    const remaining = unredactedFields(redacted)
    if (Object.keys(remaining).length) {
      for (const [path, count] of Object.entries(remaining)) state.unredactedCanaryFields[path] = (state.unredactedCanaryFields[path] || 0) + count
      throw new Error("raw-marker-remains")
    }
    const clean = JSON.stringify(redacted)
    const upstream = await fetch(`${process.env.PROVIDER_URL}${req.url}`, { method: "POST", headers: { "content-type": "application/json", authorization: "Bearer synthetic" }, body: clean })
    if (!upstream.ok) throw new Error("provider-refused")
    state.transformed++
    res.writeHead(upstream.status, {
      "content-type": upstream.headers.get("content-type") || "text/event-stream",
      "cache-control": "no-cache",
    })
    for await (const chunk of upstream.body) res.write(chunk)
    return res.end()
  } catch {
    state.redactionErrors++
    return res.writeHead(502).end("local redaction unavailable")
  }
}).listen(8080, "0.0.0.0")

import http from "node:http"

const raw = ["Jean Dupont", "jean.dupont@example.test", "+33 6 12 34 56 78"]
const rawLabels = ["person", "email", "phone"]
const state = { requests: 0, transformed: 0, rawAtRelay: 0, haciendaCalls: 0, haciendaEntities: 0, redactionErrors: 0, lastRedactionFailure: null, lastRemainingKinds: [], providerErrors: 0 }
let redactionTail = Promise.resolve()
const containsRaw = (value) => raw.some((item) => value.includes(item))

const redactMessages = async (messages) => {
  if (!Array.isArray(messages) || messages.some((message) =>
    !message || typeof message !== "object" || Array.isArray(message) ||
    typeof message.content !== "string" || Object.keys(message).some((key) => !["role", "content"].includes(key)))) {
    const error = new Error("unsupported request shape")
    error.code = "unsupported-request-shape"
    throw error
  }
  const text = JSON.stringify(messages)
  state.haciendaCalls++
  const response = await fetch(`${process.env.HACIENDA_URL}/v1/pii/redact`, {
    method: "POST",
    headers: { authorization: `Bearer ${process.env.HACIENDA_TOKEN}`, "content-type": "application/json" },
    body: JSON.stringify({ text }),
    signal: AbortSignal.timeout(240_000),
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
  try {
    const parsed = JSON.parse(result.redacted_text)
    if (!Array.isArray(parsed)) throw new Error()
    return parsed
  } catch {
    const error = new Error("Hacienda response did not preserve the message JSON")
    error.code = "redacted-messages-invalid-json"
    throw error
  }
}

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
  state.requests++
  if (containsRaw(JSON.stringify(body))) state.rawAtRelay++

  let clean
  try {
    const redaction = redactionTail.then(() => redactMessages(body.messages))
    redactionTail = redaction.then(() => undefined, () => undefined)
    clean = JSON.stringify({ ...body, messages: await redaction })
    if (containsRaw(clean)) throw new Error("raw marker remains in transformed body")
  } catch (error) {
    state.redactionErrors++
    state.lastRedactionFailure = typeof error.code === "string" ? error.code : error.name === "TimeoutError" ? "hacienda-timeout" : "redaction-internal-error"
    res.writeHead(502).end("local redaction unavailable")
    return
  }

  try {
    const upstream = await fetch(`${process.env.PROVIDER_URL}${req.url}`, {
      method: "POST",
      headers: { "content-type": "application/json", authorization: "Bearer synthetic" },
      body: clean,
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
    for await (const chunk of upstream.body) res.write(chunk)
    res.end()
  } catch {
    state.providerErrors++
    res.writeHead(502).end("provider unavailable")
  }
})

server.listen(8080, "0.0.0.0")

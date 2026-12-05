import http from "node:http"

const raw = ["Jean Dupont", "jean.dupont@example.test", "+33 6 12 34 56 78"]
const state = { requests: 0, transformed: 0, rawAtRelay: 0, haciendaCalls: 0, redactionErrors: 0, providerErrors: 0, protocols: {} }
const textFields = new Set(["input", "instructions", "content", "text", "input_text", "system", "system_prompt", "prompt", "messages"])
const containsRaw = (value) => raw.some((item) => value.includes(item))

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
    if (!response.ok) throw new Error("hacienda-refused")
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

const sendEvent = (res, event, data) => res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`)
function fakeResponse(path, res) {
  if (path.endsWith("/responses")) {
    const response = { id: "resp-probe", object: "response", status: "in_progress", output: [] }
    const item = { id: "msg-probe", type: "message", role: "assistant", content: [] }
    sendEvent(res, "response.created", { type: "response.created", response })
    sendEvent(res, "response.output_item.added", { type: "response.output_item.added", output_index: 0, item })
    sendEvent(res, "response.content_part.added", { type: "response.content_part.added", item_id: item.id, output_index: 0, content_index: 0, part: { type: "output_text", text: "" } })
    sendEvent(res, "response.output_text.delta", { type: "response.output_text.delta", item_id: item.id, output_index: 0, content_index: 0, delta: "OK" })
    sendEvent(res, "response.output_text.done", { type: "response.output_text.done", item_id: item.id, output_index: 0, content_index: 0, text: "OK" })
    sendEvent(res, "response.content_part.done", { type: "response.content_part.done", item_id: item.id, output_index: 0, content_index: 0, part: { type: "output_text", text: "OK" } })
    sendEvent(res, "response.output_item.done", { type: "response.output_item.done", output_index: 0, item: { ...item, content: [{ type: "output_text", text: "OK", annotations: [] }] } })
    sendEvent(res, "response.completed", { type: "response.completed", response: { ...response, status: "completed", output: [{ ...item, content: [{ type: "output_text", text: "OK", annotations: [] }] }] } })
    return
  }
  const id = "msg_probe"
  sendEvent(res, "message_start", { type: "message_start", message: { id, type: "message", role: "assistant", model: "probe-model", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 0 } } })
  sendEvent(res, "content_block_start", { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } })
  sendEvent(res, "content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "OK" } })
  sendEvent(res, "content_block_stop", { type: "content_block_stop", index: 0 })
  sendEvent(res, "message_delta", { type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 1 } })
  sendEvent(res, "message_stop", { type: "message_stop" })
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
  state.protocols[protocol] = (state.protocols[protocol] || 0) + 1
  if (containsRaw(JSON.stringify(body))) state.rawAtRelay++
  try {
    const clean = JSON.stringify(await redact(body))
    if (containsRaw(clean)) throw new Error("raw-marker-remains")
    const upstream = await fetch(`${process.env.PROVIDER_URL}${req.url}`, { method: "POST", headers: { "content-type": "application/json", authorization: "Bearer synthetic" }, body: clean })
    if (!upstream.ok) throw new Error("provider-refused")
    state.transformed++
    res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache", connection: "keep-alive" })
    fakeResponse(req.url, res)
    return res.end()
  } catch {
    state.redactionErrors++
    return res.writeHead(502).end("local redaction unavailable")
  }
}).listen(8080, "0.0.0.0")

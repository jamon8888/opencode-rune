import http from "node:http"

const state = { catalogRequests: 0, requests: 0, authBearer: 0, accountId: 0, gatewayToken: 0 }
const sendEvent = (res, event, data) => res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`)

http.createServer(async (req, res) => {
  if (req.url === "/audit") return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(state))
  if (req.method === "GET" && req.url === "/catalog") {
    state.catalogRequests++
    return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify({ models: [] }))
  }
  for await (const _chunk of req) {}
  state.requests++
  state.authBearer += /^Bearer \S+$/.test(req.headers.authorization || "") ? 1 : 0
  state.accountId += req.headers["chatgpt-account-id"] === "synthetic-account" ? 1 : 0
  state.gatewayToken += req.headers["x-hacienda-gateway-token"] === "synthetic-gateway-token" ? 1 : 0
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" })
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
  res.end()
}).listen(8182, "0.0.0.0")

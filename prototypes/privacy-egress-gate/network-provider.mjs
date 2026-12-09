import http from "node:http"

const state = { requests: 0, rawCanaries: 0, pseudonymizedCanaries: 0 }
const server = http.createServer(async (req, res) => {
  if (req.url === "/audit") {
    res.writeHead(200, { "content-type": "application/json" })
    res.end(JSON.stringify(state))
    return
  }
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  const body = Buffer.concat(chunks).toString()
  state.requests++
  if (body.includes("RAW_CANARY_PERSON")) state.rawCanaries++
  if (body.includes("PERSON_TOKEN_1")) state.pseudonymizedCanaries++
  if (body.includes("RAW_CANARY_PERSON")) {
    res.writeHead(403).end("raw canary received")
    return
  }
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" })
  res.end('data: {"id":"probe","object":"chat.completion.chunk","created":1,"model":"probe-model","choices":[{"index":0,"delta":{"role":"assistant","content":"OK"},"finish_reason":null}]}\n\ndata: {"id":"probe","object":"chat.completion.chunk","created":1,"model":"probe-model","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n')
})

server.listen(8182, "0.0.0.0")

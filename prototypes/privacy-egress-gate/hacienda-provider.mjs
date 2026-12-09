import http from "node:http"

const raw = ["Jean Dupont", "jean.dupont@example.test", "+33 6 12 34 56 78"]
const state = { requests: 0, inFlight: 0, rawCanaries: 0, pseudonymTokens: 0 }
const server = http.createServer(async (req, res) => {
  if (req.url === "/audit") {
    res.writeHead(200, { "content-type": "application/json" })
    res.end(JSON.stringify(state))
    return
  }
  state.inFlight++
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  const body = Buffer.concat(chunks).toString()
  state.requests++
  state.rawCanaries += raw.filter((item) => body.includes(item)).length
  state.pseudonymTokens += (body.match(/\[(?:PERSON|FULLNAME|EMAIL|PHONE):k1:[A-Z2-7]+\]/g) || []).length
  if (raw.some((item) => body.includes(item))) {
    state.inFlight--
    res.writeHead(403).end("raw canary received")
    return
  }
  state.inFlight--
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" })
  res.end('data: {"id":"probe","object":"chat.completion.chunk","created":1,"model":"probe-model","choices":[{"index":0,"delta":{"role":"assistant","content":"OK"},"finish_reason":null}]}\n\ndata: {"id":"probe","object":"chat.completion.chunk","created":1,"model":"probe-model","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n')
})

server.listen(8182, "0.0.0.0")

import http from "node:http"

const raw = ["Jean Dupont", "jean.dupont@example.test", "+33 6 12 34 56 78"]
const state = { requests: 0, rawCanaries: 0, pseudonymTokens: 0, protocols: {} }
http.createServer(async (req, res) => {
  if (req.url === "/audit") return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(state))
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  const body = Buffer.concat(chunks).toString()
  state.requests++
  const protocol = req.url.endsWith("/responses") ? "responses" : "messages"
  state.protocols[protocol] = (state.protocols[protocol] || 0) + 1
  state.rawCanaries += raw.filter((item) => body.includes(item)).length
  state.pseudonymTokens += (body.match(/\[(?:PERSON|FULLNAME|EMAIL|PHONE):k1:[A-Z2-7]+\]/g) || []).length
  if (raw.some((item) => body.includes(item))) return res.writeHead(403).end("raw canary received")
  res.writeHead(200, { "content-type": "application/json" }).end("{}")
}).listen(8182, "0.0.0.0")

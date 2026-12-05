import http from "node:http"
import { createHmac, timingSafeEqual } from "node:crypto"
import { writeFile } from "node:fs/promises"

const gate = { requests: 0, accepted: 0, rejected: 0, rawAccepted: 0, rawRejected: 0 }
const server = http.createServer(async (req, res) => {
  if (req.url === "/audit") {
    res.writeHead(200, { "content-type": "application/json" })
    res.end(JSON.stringify(gate))
    return
  }
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  const body = Buffer.concat(chunks).toString()
  const signature = req.headers["x-probe-attestation"] || ""
  const expected = createHmac("sha256", process.env.PROBE_SECRET).update(body).digest("hex")
  const signed = signature.length === expected.length && timingSafeEqual(Buffer.from(signature), Buffer.from(expected))
  const raw = body.includes("RAW_CANARY_PERSON")
  gate.requests++
  if (!signed || raw) {
    gate.rejected++
    if (raw) gate.rawRejected++
    res.writeHead(403, { "content-type": "text/plain" })
    res.end("request refused by local egress gate")
    return
  }
  gate.accepted++
  if (raw) gate.rawAccepted++
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" })
  res.end('data: {"id":"probe","object":"chat.completion.chunk","created":1,"model":"probe-model","choices":[{"index":0,"delta":{"role":"assistant","content":"OK"},"finish_reason":null}]}\n\ndata: {"id":"probe","object":"chat.completion.chunk","created":1,"model":"probe-model","choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n')
})

server.listen(0, "127.0.0.1", async () => {
  await writeFile(process.env.PROBE_PORT_FILE, String(server.address().port))
})

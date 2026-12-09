import http from "node:http"

const server = http.createServer((request, response) => {
  console.log(`probe-request ${request.method} ${request.url}`)
  const upstream = http.request({ hostname: "127.0.0.1", port: 4097, method: request.method, path: request.url, headers: request.headers }, (result) => {
    console.log(`probe-response ${request.method} ${request.url} ${result.statusCode}`)
    response.writeHead(result.statusCode ?? 502, result.headers)
    if (request.url !== "/api/event") return result.pipe(response)
    let pending = ""
    result.on("data", (chunk) => {
      pending += chunk.toString()
      const lines = pending.split("\n")
      pending = lines.pop() ?? ""
      for (const line of lines) {
        if (!line.startsWith("data:")) continue
        try {
          const event = JSON.parse(line.slice(5).trim())
          if (typeof event.type === "string") console.log(`probe-sse ${event.type}`)
        } catch {}
      }
    })
    result.pipe(response)
  })
  upstream.on("error", () => {
    if (!response.headersSent) response.writeHead(502)
    response.end()
  })
  request.pipe(upstream)
})

server.listen(4096, "127.0.0.1")

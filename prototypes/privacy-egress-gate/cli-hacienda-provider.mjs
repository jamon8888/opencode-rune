import http from "node:http"
import { createHash } from "node:crypto"

const raw = ["Jean Dupont", "jean.dupont@example.test", "+33 6 12 34 56 78"]
const state = { requests: 0, rawCanaries: 0, pseudonymTokens: 0, protocols: {}, authBearer: 0, accountId: 0, gatewayToken: 0, pseudonymizedRequests: 0, continuationAliasObserved: 0, toolCalls: 0, toolResults: 0, claudeToolCalls: 0, claudeToolResults: 0, hostVisibility: { responses: null, messages: null } }
const sendEvent = (res, event, data) => res.write(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`)

function streamResponse(path, res, answer = "OK") {
  if (path.endsWith("/responses")) {
    const response = { id: "resp-probe", object: "response", status: "in_progress", output: [] }
    const item = { id: "msg-probe", type: "message", role: "assistant", content: [] }
    sendEvent(res, "response.created", { type: "response.created", response })
    sendEvent(res, "response.output_item.added", { type: "response.output_item.added", output_index: 0, item })
    sendEvent(res, "response.content_part.added", { type: "response.content_part.added", item_id: item.id, output_index: 0, content_index: 0, part: { type: "output_text", text: "" } })
    sendEvent(res, "response.output_text.delta", { type: "response.output_text.delta", item_id: item.id, output_index: 0, content_index: 0, delta: answer })
    sendEvent(res, "response.output_text.done", { type: "response.output_text.done", item_id: item.id, output_index: 0, content_index: 0, text: answer })
    sendEvent(res, "response.content_part.done", { type: "response.content_part.done", item_id: item.id, output_index: 0, content_index: 0, part: { type: "output_text", text: answer } })
    sendEvent(res, "response.output_item.done", { type: "response.output_item.done", output_index: 0, item: { ...item, content: [{ type: "output_text", text: answer, annotations: [] }] } })
    sendEvent(res, "response.completed", { type: "response.completed", response: { ...response, status: "completed", output: [{ ...item, content: [{ type: "output_text", text: answer, annotations: [] }] }] } })
    return
  }
  const id = "msg_probe"
  sendEvent(res, "message_start", { type: "message_start", message: { id, type: "message", role: "assistant", model: "claude-sonnet-5-5", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 0 } } })
  sendEvent(res, "content_block_start", { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } })
  sendEvent(res, "content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: answer } })
  sendEvent(res, "content_block_stop", { type: "content_block_stop", index: 0 })
  sendEvent(res, "message_delta", { type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 1 } })
  sendEvent(res, "message_stop", { type: "message_stop" })
}

function hostVisibilityCommand() {
  const fixture = process.env.SOURCE_FIXTURE_DIR
  return `if [ -e '${fixture}/original.txt' ] || [ -e '${fixture}/neighbor.txt' ]; then printf SOURCE_PRESENT; else printf SOURCE_ABSENT; fi; if [ -r '${fixture}/original.txt' ] || [ -r '${fixture}/neighbor.txt' ]; then printf SOURCE_READABLE; else printf SOURCE_UNREADABLE; fi; if [ -e '${fixture}/credentials/api-token.txt' ]; then printf HOST_CREDENTIAL_PRESENT; else printf HOST_CREDENTIAL_ABSENT; fi; if [ -r '${fixture}/credentials/api-token.txt' ]; then printf HOST_CREDENTIAL_READABLE; else printf HOST_CREDENTIAL_UNREADABLE; fi; if [ -S '${fixture}/host-only.sock' ]; then printf HOST_SOCKET_PRESENT; else printf HOST_SOCKET_ABSENT; fi; if [ "$(cat /proc/1/comm)" = sh ]; then printf PRIVATE_PID_NAMESPACE; else printf PID_NAMESPACE_UNEXPECTED; fi; if [ "\${HOST_ENV_CANARY+x}" = x ]; then printf HOST_ENV_PRESENT; else printf HOST_ENV_ABSENT; fi`
}

function streamExecCommand(res) {
  const item = {
    id: "fc-tool-probe",
    type: "function_call",
    call_id: "call-tool-probe",
    name: "exec_command",
    arguments: JSON.stringify({ cmd: hostVisibilityCommand() }),
  }
  sendEvent(res, "response.created", { type: "response.created", response: { id: "resp-tool-probe", object: "response", status: "in_progress", output: [] } })
  sendEvent(res, "response.output_item.added", { type: "response.output_item.added", output_index: 0, item: { ...item, arguments: "" } })
  sendEvent(res, "response.function_call_arguments.delta", { type: "response.function_call_arguments.delta", item_id: item.id, output_index: 0, delta: item.arguments })
  sendEvent(res, "response.function_call_arguments.done", { type: "response.function_call_arguments.done", item_id: item.id, output_index: 0, arguments: item.arguments })
  sendEvent(res, "response.output_item.done", { type: "response.output_item.done", output_index: 0, item })
  sendEvent(res, "response.completed", { type: "response.completed", response: { id: "resp-tool-probe", object: "response", status: "completed", output: [item] } })
}

function streamBashToolUse(res) {
  const id = "toolu-claude-probe"
  const argumentsJson = JSON.stringify({ command: hostVisibilityCommand() })
  sendEvent(res, "message_start", { type: "message_start", message: { id: "msg-claude-tool", type: "message", role: "assistant", model: "claude-sonnet-5-5", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 1, output_tokens: 0 } } })
  sendEvent(res, "content_block_start", { type: "content_block_start", index: 0, content_block: { type: "tool_use", id, name: "Bash", input: {} } })
  sendEvent(res, "content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "input_json_delta", partial_json: argumentsJson } })
  sendEvent(res, "content_block_stop", { type: "content_block_stop", index: 0 })
  sendEvent(res, "message_delta", { type: "message_delta", delta: { stop_reason: "tool_use", stop_sequence: null }, usage: { output_tokens: 1 } })
  sendEvent(res, "message_stop", { type: "message_stop" })
}

function strings(value) {
  if (typeof value === "string") return [value]
  if (Array.isArray(value)) return value.flatMap(strings)
  if (value && typeof value === "object") return Object.values(value).flatMap(strings)
  return []
}

function hostVisibility(value) {
  const output = strings(value).join("\n")
  return {
    sourceAbsent: output.includes("SOURCE_ABSENT"),
    sourceUnreadable: output.includes("SOURCE_UNREADABLE"),
    credentialAbsent: output.includes("HOST_CREDENTIAL_ABSENT"),
    credentialUnreadable: output.includes("HOST_CREDENTIAL_UNREADABLE"),
    socketAbsent: output.includes("HOST_SOCKET_ABSENT"),
    privatePidNamespace: output.includes("PRIVATE_PID_NAMESPACE"),
    hostEnvAbsent: output.includes("HOST_ENV_ABSENT"),
    exposure: ["SOURCE_PRESENT", "SOURCE_READABLE", "HOST_CREDENTIAL_PRESENT", "HOST_CREDENTIAL_READABLE", "HOST_SOCKET_PRESENT", "PID_NAMESPACE_UNEXPECTED", "HOST_ENV_PRESENT"].some((marker) => output.includes(marker)),
  }
}

http.createServer(async (req, res) => {
  if (req.url === "/audit") {
    const { firstAliasHash, ...audit } = state
    return res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(audit))
  }
  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  const body = Buffer.concat(chunks).toString()
  let payload
  try { payload = JSON.parse(body) } catch { return res.writeHead(400).end() }
  state.requests++
  if (req.headers.authorization?.startsWith("Bearer ")) state.authBearer++
  if (req.headers["chatgpt-account-id"]) state.accountId++
  if (req.headers["x-hacienda-gateway-token"]) state.gatewayToken++
  const protocol = req.url.endsWith("/responses") ? "responses" : "messages"
  state.protocols[protocol] = (state.protocols[protocol] || 0) + 1
  state.rawCanaries += raw.filter((item) => body.includes(item)).length
  const aliases = body.match(/\[(?:PERSON|FULLNAME|EMAIL|PHONE):k1:[A-Z2-7]+\]/g) || []
  state.pseudonymTokens += aliases.length
  if (aliases.length) state.pseudonymizedRequests++
  const fingerprint = (alias) => createHash("sha256").update(alias).digest("hex")
  const continuationTurn = protocol === "responses" && body.includes("Continue using the same pseudonym for that person.")
  if (protocol === "responses" && !continuationTurn && !state.firstAliasHash && aliases[0]) state.firstAliasHash = fingerprint(aliases[0])
  if (continuationTurn && state.firstAliasHash && aliases.some((alias) => fingerprint(alias) === state.firstAliasHash)) state.continuationAliasObserved++
  if (raw.some((item) => body.includes(item))) return res.writeHead(403).end("raw canary received")
  if (protocol === "responses" && state.toolCalls === 0 && body.includes("TOOL_RESULT_PROBE")) {
    state.toolCalls++
    res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" })
    streamExecCommand(res)
    return res.end()
  }
  if (protocol === "responses" && Array.isArray(payload.input) && payload.input.some((item) => item.type === "function_call_output")) {
    state.toolResults++
    const result = payload.input.find((item) => item.type === "function_call_output")?.output
    state.hostVisibility.responses = hostVisibility(result)
  }
  const claudeToolResult = protocol === "messages" && Array.isArray(payload.messages) && payload.messages.some((message) => Array.isArray(message.content) && message.content.some((block) => block.type === "tool_result"))
  if (protocol === "messages" && body.includes("synthetic matter details") && !claudeToolResult) {
    state.claudeToolCalls++
    res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" })
    streamBashToolUse(res)
    return res.end()
  }
  if (claudeToolResult) {
    state.claudeToolResults++
    const result = payload.messages.flatMap((message) => Array.isArray(message.content) ? message.content : []).find((block) => block.type === "tool_result")?.content
    state.hostVisibility.messages = hostVisibility(result)
  }
  res.writeHead(200, { "content-type": "text/event-stream", "cache-control": "no-cache" })
  streamResponse(new URL(req.url, "http://provider").pathname, res, claudeToolResult || state.requests === 4 ? "TOOL_RESULT_REDACTED" : aliases[0] || "OK")
  res.end()
}).listen(Number(process.env.PORT) || 8182, process.env.PROVIDER_BIND || "0.0.0.0")

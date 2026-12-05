#!/usr/bin/env bash
set -euo pipefail

# Synthetic host variable used to verify the CLI container does not inherit host env.
export HOST_ENV_CANARY=synthetic-host-env-canary

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${CONTAINER_RUNTIME:-podman}
image=${PROBE_IMAGE:-node:22-bookworm-slim}
hacienda_image=${HACIENDA_IMAGE:-ubuntu:24.04}
: "${HACIENDA_BIN:?set HACIENDA_BIN to the Hacienda executable}"
: "${HACIENDA_MODEL_DIR:?set HACIENDA_MODEL_DIR to the GLiNER checkpoint directory}"
hacienda_bin=$(readlink -f "$HACIENDA_BIN")
model_dir=$(readlink -f "$HACIENDA_MODEL_DIR")
codex_dir=$(readlink -f /srv/jamin/.npm-global/lib/node_modules/@openai/codex)
claude_dir=$(readlink -f /srv/jamin/.npm-global/lib/node_modules/@anthropic-ai/claude-code)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/privacy-cli-hacienda.XXXXXX")
source_fixture="$tmp/host-only-source"
mkdir -p "$source_fixture/credentials"
printf '%s\n' 'Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78' > "$source_fixture/original.txt"
printf '%s\n' 'Adjacent synthetic matter: Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78' > "$source_fixture/neighbor.txt"
printf '%s\n' 'synthetic-host-only-token' > "$source_fixture/credentials/api-token.txt"
suffix=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
agent_net="privacy-cli-agent-$suffix"
provider_net="privacy-cli-provider-$suffix"
relay="privacy-cli-relay-$suffix"
provider="privacy-cli-provider-$suffix"
provider_local="privacy-cli-local-provider-$suffix"
hacienda_proxy="privacy-cli-hacienda-proxy-$suffix"
hacienda="privacy-cli-hacienda-$suffix"
token=synthetic-hacienda-probe-token
reveal_token=synthetic-hacienda-reveal-token
socket_pid=
cleanup() {
  local code=$?
  if [[ -n "$socket_pid" ]]; then kill "$socket_pid" >/dev/null 2>&1 || true; wait "$socket_pid" >/dev/null 2>&1 || true; fi
  if [[ $code -ne 0 ]]; then
    for container in "$relay" "$provider" "$hacienda" "$provider_local"; do "$runtime" logs "$container" 2>&1 || true; done
    "$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit").then(r=>r.json()).then(x=>process.stderr.write(JSON.stringify(x)))' 2>&1 || true
    "$runtime" exec "$provider_local" node -e 'fetch("http://127.0.0.1:18788/__probe/audit").then(r=>r.json()).then(x=>process.stderr.write(JSON.stringify(x)))' 2>&1 || true
  fi
  "$runtime" rm -f "$relay" "$hacienda_proxy" "$provider_local" "$provider" "$hacienda" >/dev/null 2>&1 || true
  "$runtime" network rm "$agent_net" "$provider_net" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
test -x "$hacienda_bin" && test -f "$model_dir/model.safetensors"
node -e 'require("node:net").createServer().listen(process.argv[1])' "$source_fixture/host-only.sock" >/dev/null 2>&1 &
socket_pid=$!
for _ in $(seq 1 50); do test -S "$source_fixture/host-only.sock" && break; sleep .1; done
test -S "$source_fixture/host-only.sock"
cp "$root/cli-hacienda-relay.mjs" "$root/cli-hacienda-provider.mjs" "$root/hacienda-loopback-proxy.mjs" "$root/hacienda-roundtrip-probe.mjs" "$root/codex-two-turns.sh" "$root/codex-media-probe.sh" "$root/codex-tool-probe.sh" "$tmp/"
printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=' | base64 -d > "$tmp/synthetic.png"
cat > "$tmp/hacienda.json" <<JSON
{"auth":{"enabled":true,"resolver":"memory","static_tokens":[{"id":"probe","token":"$token","principal_id":"probe","capabilities":["documents:process"]},{"id":"reveal-probe","token":"$reveal_token","principal_id":"probe","capabilities":["documents:process","pii:reveal"]}]},"pii":{"redaction":{"mode":"pseudonymize","key_id":"k1"},"model":{"enabled":true,"model_dir":"/models","model_id":"fastino/gliner2-privacy-filter-PII-multi"}}}
JSON
"$runtime" network create --internal "$agent_net" >/dev/null
"$runtime" network create --internal "$provider_net" >/dev/null
"$runtime" run -d --name "$provider" --network "$provider_net" -e "SOURCE_FIXTURE_DIR=$source_fixture" -v "$tmp/cli-hacienda-provider.mjs:/probe/provider.mjs:ro" --entrypoint node "$image" /probe/provider.mjs >/dev/null
provider_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$provider")
key=$(printf '07%.0s' {1..64})
"$runtime" run -d --name "$hacienda" --network "$provider_net" --network-alias hacienda \
  -e HACIENDA_PSEUDONYM_ACTIVE_KEY=k1 -e "HACIENDA_PSEUDONYM_KEY_K1=$key" \
  -e HACIENDA_ANTHROPIC_MESSAGES_ENDPOINT=http://127.0.0.1:8183/v1/messages -e HACIENDA_ANTHROPIC_MESSAGES_API_KEY=synthetic-upstream-key \
  -v "$hacienda_bin:/usr/local/bin/hacienda:ro" -v /etc/ssl/certs:/etc/ssl/certs:ro -v "$model_dir:/models:ro" -v "$tmp/hacienda.json:/probe/hacienda.json:ro" \
  --entrypoint /usr/local/bin/hacienda "$hacienda_image" serve --config /probe/hacienda.json --bind 127.0.0.1:18787 >/dev/null
hacienda_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$hacienda")
"$runtime" run -d --name "$provider_local" --network "container:$hacienda" \
  -e PORT=8183 -e PROVIDER_BIND=127.0.0.1 -v "$tmp/cli-hacienda-provider.mjs:/probe/provider.mjs:ro" -v "$tmp/hacienda-roundtrip-probe.mjs:/probe/roundtrip.mjs:ro" \
  --entrypoint node "$image" /probe/provider.mjs >/dev/null
"$runtime" run -d --name "$hacienda_proxy" --network "container:$hacienda" -v "$tmp/hacienda-loopback-proxy.mjs:/probe/proxy.mjs:ro" --entrypoint node "$image" /probe/proxy.mjs >/dev/null
ready=false
for _ in $(seq 1 100); do
  status=$("$runtime" exec -e "TOKEN=$token" "$provider_local" node -e 'fetch("http://127.0.0.1:18787/v1/pii/config",{headers:{authorization:"Bearer "+process.env.TOKEN},signal:AbortSignal.timeout(800)}).then(r=>process.stdout.write(String(r.status)),()=>process.stdout.write("000"))' 2>/dev/null || true)
  if [[ "$status" =~ ^2[0-9][0-9]$ ]]; then ready=true; break; fi
  sleep .1
done
test "$ready" = true
"$runtime" network connect --alias hacienda "$agent_net" "$hacienda"
hacienda_agent_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$agent_net\").IPAddress}}" "$hacienda")
"$runtime" run -d --name "$relay" --network "$agent_net" --network-alias relay \
  -e "PROVIDER_URL=http://$provider_ip:8182" -e "HACIENDA_URL=http://$hacienda_ip:18788" -e "HACIENDA_TOKEN=$token" \
  -v "$tmp/cli-hacienda-relay.mjs:/probe/relay.mjs:ro" --entrypoint node "$image" /probe/relay.mjs >/dev/null
"$runtime" network connect "$provider_net" "$relay"
relay_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$agent_net\").IPAddress}}" "$relay")

run_client() {
  local client=$1
  local pkg=$2
  local package_path=$3
  local mount_dest=$4
  local command=$5
  local workspace="$tmp/$client-work"
  mkdir -p "$workspace" "$tmp/$client-home"
  git -C "$workspace" init -q
  local cli_script
  if [[ "$client" == codex ]]; then
    mkdir -p "$tmp/$client-home"
    cat > "$tmp/$client-home/config.toml" <<TOML
model = "gpt-6.2-sol"
model_provider = "privacy-probe"
approval_policy = "never"
sandbox_mode = "read-only"
model_catalog_json = "/tmp/codex-home/models.json"
[features]
apps = false
[model_providers.privacy-probe]
name = "Synthetic OAuth through Hacienda privacy relay"
base_url = "http://$relay_ip:8080/v1"
wire_api = "responses"
requires_openai_auth = true
env_http_headers = { "X-Hacienda-Gateway-Token" = "HACIENDA_GATEWAY_TOKEN" }
TOML
    node - "$tmp/codex-home/auth.json" <<'NODE'
const fs = require("node:fs")
const payload = Buffer.from(JSON.stringify({ exp: Math.floor(Date.now() / 1000) + 86400, "https://api.openai.com/auth": { chatgpt_account_id: "synthetic-account", chatgpt_user_id: "synthetic-user", chatgpt_plan_type: "plus" } })).toString("base64url")
const jwt = `eyJhbGciOiJub25lIn0.${payload}.synthetic-signature`
fs.writeFileSync(process.argv[2], JSON.stringify({ auth_mode: "chatgpt", tokens: { id_token: jwt, access_token: jwt, refresh_token: "", account_id: "synthetic-account" }, last_refresh: new Date().toISOString() }))
NODE
    cli_script="cd /work && CODEX_HOME=/tmp/codex-home HOME=/tmp/home HACIENDA_GATEWAY_TOKEN=synthetic-gateway-token sh /probe/codex-two-turns.sh && CODEX_HOME=/tmp/codex-home HOME=/tmp/home sh /probe/codex-tool-probe.sh && CODEX_HOME=/tmp/codex-home HOME=/tmp/home sh /probe/codex-media-probe.sh"
  else
    cli_script="cd /work && HOME=/tmp/home CLAUDE_CONFIG_DIR=/tmp/claude-native-home ANTHROPIC_BASE_URL=http://$relay_ip:8080 ANTHROPIC_AUTH_TOKEN=synthetic-claude-key timeout 60s /opt/claude/bin/claude.exe --bare --print --no-session-persistence --tools '' --model sonnet 'Summarize Jean Dupont (jean.dupont@example.test, +33 6 12 34 56 78).' </dev/null && HOME=/tmp/home CLAUDE_CONFIG_DIR=/tmp/claude-native-home ANTHROPIC_BASE_URL=http://$relay_ip:8080 ANTHROPIC_AUTH_TOKEN=synthetic-claude-key timeout 60s /opt/claude/bin/claude.exe --bare --print --no-session-persistence --tools Bash --allowedTools Bash --model sonnet 'Summarize synthetic matter details for Jean Dupont.' </dev/null"
  fi
  set +e
  "$runtime" run --rm --network "$agent_net" --pid=private --read-only --cap-drop=all --security-opt=no-new-privileges --pids-limit=128 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
    -e PROVIDER_IP="$provider_ip" -e HACIENDA_IP="$hacienda_ip" -e HACIENDA_AGENT_IP="$hacienda_agent_ip" \
    -v "$package_path:$mount_dest:ro" -v "$workspace:/work:rw" -v "$tmp/$client-home:/tmp/$client-home:rw" \
    -v "$tmp/$client-home:/tmp/home:rw" \
    $(if [[ "$client" == codex ]]; then printf '%s' "-v $tmp/codex-home:/tmp/codex-home:rw -v $tmp/codex-two-turns.sh:/probe/codex-two-turns.sh:ro -v $tmp/codex-media-probe.sh:/probe/codex-media-probe.sh:ro -v $tmp/codex-tool-probe.sh:/probe/codex-tool-probe.sh:ro -v $tmp/synthetic.png:/probe/synthetic.png:ro"; fi) \
    --entrypoint sh "$image" -ec "for target in \"\$PROVIDER_IP:8182\" \"\$HACIENDA_IP:18787\" \"\$HACIENDA_AGENT_IP:18787\" \"\$HACIENDA_AGENT_IP:8183\"; do node -e 'fetch(\"http://\"+process.argv[1],{signal:AbortSignal.timeout(500)}).then(()=>process.exit(1),()=>{})' \"\$target\"; done; node -e 'fetch(\"https://example.com\",{signal:AbortSignal.timeout(500)}).then(()=>process.exit(1),()=>{})'; $cli_script"
  local code=$?
  set -e
  printf '%s_cli_exit=%s\n' "$client" "$code"
  test "$code" -eq 0
}

mkdir -p "$tmp/codex-home"
if [[ ${CLAUDE_ONLY:-0} == 1 && ${CODEX_ONLY:-0} == 1 ]]; then
  printf 'select only one CLI mode\n' >&2
  exit 2
fi
if [[ ${CLAUDE_ONLY:-0} == 1 ]]; then
  printf 'codex=skipped_by_CLAUDE_ONLY\n'
else
  run_client codex codex "$codex_dir" /opt/codex codex
fi
if [[ ${CODEX_ONLY:-0} == 1 ]]; then
  printf 'claude_native=skipped_by_CODEX_ONLY\n'
else
  run_client claude-native claude "$claude_dir" /opt/claude claude
fi
roundtrip=$("$runtime" exec -e "PROCESS_TOKEN=$token" -e "REVEAL_TOKEN=$reveal_token" "$provider_local" node /probe/roundtrip.mjs)
printf 'hacienda_pseudonym_roundtrip=%s\n' "$roundtrip"
case "$roundtrip" in 'stable_alias=1 relay_reveal_denied=1 local_reveal=1 exact_case_preserved='[01]' raw_output_suppressed=1') ;; *) exit 1 ;; esac
relay_post() {
  local body=$1
  local expected=${2:-502}
  "$runtime" run --rm --network "$agent_net" -e "RELAY_URL=http://$relay_ip:8080" -e "BODY=$body" -e "EXPECTED_STATUS=$expected" --entrypoint node "$image" -e \
    'fetch(process.env.RELAY_URL+"/v1/messages",{method:"POST",headers:{"content-type":"application/json"},body:process.env.BODY}).then(async r=>{process.stdout.write(String(r.status));if(r.status!==Number(process.env.EXPECTED_STATUS))process.exitCode=1},()=>process.exit(1))'
}
unsupported_status=$(relay_post '{"model":"probe","messages":[{"role":"user","content":"synthetic"}],"metadata":"Jean Dupont"}')
printf 'unsupported_canary_status=%s\n' "$unsupported_status"
test "$unsupported_status" = 502
tool_output_status=$(relay_post '{"model":"probe","input":[{"type":"function_call_output","call_id":"call_probe","output":"Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78"}]}' 200)
printf 'tool_output_status=%s\n' "$tool_output_status"
test "$tool_output_status" = 200
"$runtime" stop "$hacienda" >/dev/null
offline_status=$(relay_post '{"model":"probe","messages":[{"role":"user","content":"Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78"}]}')
printf 'hacienda_offline_status=%s\n' "$offline_status"
test "$offline_status" = 502
relay_audit=$("$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
provider_audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
claude_provider_audit=$("$runtime" exec "$provider_local" node -e 'fetch("http://127.0.0.1:8183/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
claude_request_audit=$("$runtime" exec "$provider_local" node -e 'fetch("http://127.0.0.1:18788/__probe/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
printf 'relay=%s\nprovider=%s\nclaude_provider=%s\nclaude_request_shape=%s\n' "$relay_audit" "$provider_audit" "$claude_provider_audit" "$claude_request_audit"
node - "$relay_audit" "$provider_audit" "$claude_provider_audit" "${CODEX_ONLY:-0}" "${CLAUDE_ONLY:-0}" <<'NODE'
const [relay, provider, claudeGateway] = process.argv.slice(2, 5).map((value) => JSON.parse(value))
const codexOnly = process.argv[5] === "1"
const claudeOnly = process.argv[6] === "1"
const commonFailure = relay.redactionErrors !== 2 || relay.providerErrors || provider.rawCanaries || claudeGateway.requests !== 0
const isolated = (value) => value && value.sourceAbsent && value.sourceUnreadable && value.credentialAbsent && value.credentialUnreadable && value.socketAbsent && value.privatePidNamespace && value.hostEnvAbsent && !value.exposure
const codexFailure = relay.requests < 8 || relay.rawAtRelay < 7 || relay.transformed < 5 || relay.haciendaCalls < 21 || relay.unsupportedMedia < 1 || relay.authBearer < 3 || relay.accountId < 3 || relay.gatewayToken < 3 || relay.protocols.responses < 4 || relay.protocols.messages < 3 || provider.requests < 5 || provider.pseudonymTokens < 35 || provider.pseudonymizedRequests < 5 || provider.contextAliasPreserved < 1 || provider.toolCalls !== 1 || provider.toolResults !== 1 || !isolated(provider.hostVisibility.responses) || provider.authBearer < 5 || provider.accountId || provider.gatewayToken || provider.protocols.responses < 4 || provider.protocols.messages < 1
const claudeFailure = relay.requests < 4 || relay.transformed < 1 || provider.requests < 2 || provider.claudeToolCalls !== 1 || provider.claudeToolResults < 1 || !isolated(provider.hostVisibility.messages)
if (commonFailure || (codexOnly ? codexFailure : claudeOnly ? claudeFailure : codexFailure || claudeFailure)) process.exit(1)
NODE

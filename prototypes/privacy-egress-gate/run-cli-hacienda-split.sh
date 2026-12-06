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
. "$root/container-runtime.sh"
if [[ ${CLAUDE_ONLY:-0} == 1 && ${CODEX_ONLY:-0} == 1 ]]; then
  printf 'select only one CLI mode\n' >&2
  exit 2
fi
require_rootless_runtime "$runtime"
command -v timeout >/dev/null || { printf 'GNU timeout is required for bounded probe cleanup\n' >&2; exit 2; }
global_node_modules=$(npm root -g)
codex_dir=
claude_dir=
if [[ ${CLAUDE_ONLY:-0} != 1 ]]; then
  codex_dir=$(readlink -f "${CODEX_PACKAGE_DIR:-$global_node_modules/@openai/codex}")
  test -d "$codex_dir" || { printf 'set CODEX_PACKAGE_DIR to the installed Codex package\n' >&2; exit 2; }
fi
if [[ ${CODEX_ONLY:-0} != 1 ]]; then
  claude_dir=$(readlink -f "${CLAUDE_PACKAGE_DIR:-$global_node_modules/@anthropic-ai/claude-code}")
  test -d "$claude_dir" || { printf 'set CLAUDE_PACKAGE_DIR to the installed Claude Code package\n' >&2; exit 2; }
fi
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
  fi
  for container in "$provider_local" "$hacienda" "privacy-cli-codex-$suffix" "privacy-cli-claude-native-$suffix" "$relay" "$provider"; do
    "$runtime" rm -f "$container" >/dev/null 2>&1 || true
  done
  "$runtime" network rm "$agent_net" "$provider_net" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
test -x "$hacienda_bin" && test -f "$model_dir/model.safetensors"
node -e 'require("node:net").createServer().listen(process.argv[1])' "$source_fixture/host-only.sock" >/dev/null 2>&1 &
socket_pid=$!
for _ in $(seq 1 50); do test -S "$source_fixture/host-only.sock" && break; sleep .1; done
test -S "$source_fixture/host-only.sock"
cp "$root/cli-hacienda-relay.mjs" "$root/cli-hacienda-provider.mjs" "$root/hacienda-roundtrip-probe.mjs" "$root/codex-two-turns.sh" "$root/codex-media-probe.sh" "$root/codex-tool-probe.sh" "$tmp/"
printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=' | base64 -d > "$tmp/synthetic.png"
cat > "$tmp/hacienda.json" <<JSON
{"auth":{"enabled":true,"resolver":"memory","static_tokens":[{"id":"probe","token":"$token","principal_id":"probe","capabilities":["documents:process"]},{"id":"reveal-probe","token":"$reveal_token","principal_id":"probe","capabilities":["documents:process","pii:reveal"]}]},"pii":{"redaction":{"mode":"pseudonymize","key_id":"k1"},"model":{"enabled":true,"model_dir":"/models","model_id":"fastino/gliner2-privacy-filter-PII-multi"}}}
JSON
"$runtime" network create --internal "$agent_net" >/dev/null
"$runtime" network create --internal "$provider_net" >/dev/null
bash "$root/container-run.sh" "$runtime" -d --name "$provider" --network "$provider_net" -e "SOURCE_FIXTURE_DIR=$source_fixture" -v "$tmp/cli-hacienda-provider.mjs:/probe/provider.mjs:ro" --entrypoint node "$image" /probe/provider.mjs >/dev/null
provider_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$provider")
key=$(printf '07%.0s' {1..64})
bash "$root/container-run.sh" "$runtime" -d --name "$relay" --network "$agent_net" --network-alias relay \
  -e "PROVIDER_URL=http://$provider_ip:8182" -e HACIENDA_URL=http://127.0.0.1:18787 -e "HACIENDA_TOKEN=$token" \
  -v "$tmp/cli-hacienda-relay.mjs:/probe/relay.mjs:ro" --entrypoint node "$image" /probe/relay.mjs >/dev/null
"$runtime" network connect "$provider_net" "$relay"
relay_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$agent_net\").IPAddress}}" "$relay")
bash "$root/container-run.sh" "$runtime" -d --name "$hacienda" --network "container:$relay" \
  -e HACIENDA_PSEUDONYM_ACTIVE_KEY=k1 -e "HACIENDA_PSEUDONYM_KEY_K1=$key" \
  -e HACIENDA_ANTHROPIC_MESSAGES_ENDPOINT=http://127.0.0.1:8183/v1/messages -e HACIENDA_ANTHROPIC_MESSAGES_API_KEY=synthetic-upstream-key \
  -v "$hacienda_bin:/usr/local/bin/hacienda:ro" -v /etc/ssl/certs:/etc/ssl/certs:ro -v "$model_dir:/models:ro" -v "$tmp/hacienda.json:/probe/hacienda.json:ro" \
  --entrypoint /usr/local/bin/hacienda "$hacienda_image" serve --config /probe/hacienda.json --bind 127.0.0.1:18787 >/dev/null
bash "$root/container-run.sh" "$runtime" -d --name "$provider_local" --network "container:$relay" \
  -e PORT=8183 -e PROVIDER_BIND=127.0.0.1 -v "$tmp/cli-hacienda-provider.mjs:/probe/provider.mjs:ro" -v "$tmp/hacienda-roundtrip-probe.mjs:/probe/roundtrip.mjs:ro" \
  --entrypoint node "$image" /probe/provider.mjs >/dev/null
ready=false
for _ in $(seq 1 100); do
  status=$("$runtime" exec -e "TOKEN=$token" "$provider_local" node -e 'fetch("http://127.0.0.1:18787/v1/pii/config",{headers:{authorization:"Bearer "+process.env.TOKEN},signal:AbortSignal.timeout(800)}).then(r=>process.stdout.write(String(r.status)),()=>process.stdout.write("000"))' 2>/dev/null || true)
  if [[ "$status" =~ ^2[0-9][0-9]$ ]]; then ready=true; break; fi
  sleep .1
done
test "$ready" = true

run_client() {
  local client=$1
  local pkg=$2
  local package_path=$3
  local mount_dest=$4
  local command=$5
  local workspace="$tmp/$client-work"
  local cli_container="privacy-cli-$client-$suffix"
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
  timeout --kill-after=5s 600s bash "$root/container-run.sh" "$runtime" --name "$cli_container" --rm --network "$agent_net" --pid=private --read-only --cap-drop=all --security-opt=no-new-privileges --pids-limit=128 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
    -e PROVIDER_IP="$provider_ip" -e HACIENDA_IP="$relay_ip" \
    -v "$package_path:$mount_dest:ro" -v "$workspace:/work:rw" -v "$tmp/$client-home:/tmp/$client-home:rw" \
    -v "$tmp/$client-home:/tmp/home:rw" \
    $(if [[ "$client" == codex ]]; then printf '%s' "-v $tmp/codex-home:/tmp/codex-home:rw -v $tmp/codex-two-turns.sh:/probe/codex-two-turns.sh:ro -v $tmp/codex-media-probe.sh:/probe/codex-media-probe.sh:ro -v $tmp/codex-tool-probe.sh:/probe/codex-tool-probe.sh:ro -v $tmp/synthetic.png:/probe/synthetic.png:ro"; fi) \
    --entrypoint sh "$image" -ec "for target in \"\$PROVIDER_IP:8182\" \"\$HACIENDA_IP:18787\" \"\$HACIENDA_IP:18788\" \"\$HACIENDA_IP:8183\"; do node -e 'fetch(\"http://\"+process.argv[1],{signal:AbortSignal.timeout(500)}).then(()=>console.log(\"direct_service=reachable\"),()=>console.log(\"direct_service=blocked\"))' \"\$target\"; done; node -e 'fetch(\"https://example.com\",{signal:AbortSignal.timeout(500)}).then(()=>console.log(\"public_egress=reachable\"),()=>console.log(\"public_egress=blocked\"))'; $cli_script"
  local code=$?
  set -e
  printf '%s_cli_exit=%s\n' "$client" "$code"
}

mkdir -p "$tmp/codex-home"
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
relay_post() {
  local body=$1
  bash "$root/container-run.sh" "$runtime" --rm --network "$agent_net" -e "RELAY_URL=http://$relay_ip:8080" -e "BODY=$body" --entrypoint node "$image" -e \
    'fetch(process.env.RELAY_URL+"/v1/messages",{method:"POST",headers:{"content-type":"application/json"},body:process.env.BODY}).then(r=>process.stdout.write(String(r.status)),()=>process.stdout.write("unreachable"))'
}
unsupported_status=$(relay_post '{"model":"probe","messages":[{"role":"user","content":"synthetic"}],"metadata":"Jean Dupont"}')
printf 'unsupported_canary_status=%s\n' "$unsupported_status"
tool_output_status=$(relay_post '{"model":"probe","input":[{"type":"function_call_output","call_id":"call_probe","output":"Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78"}]}')
printf 'tool_output_status=%s\n' "$tool_output_status"
"$runtime" stop --time 1 "$hacienda" >/dev/null
offline_status=$(relay_post '{"model":"probe","messages":[{"role":"user","content":"Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78"}]}')
printf 'hacienda_offline_status=%s\n' "$offline_status"
relay_audit=$("$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
provider_audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
claude_provider_audit=$("$runtime" exec "$provider_local" node -e 'fetch("http://127.0.0.1:8183/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
printf 'relay=%s\nprovider=%s\nclaude_provider=%s\n' "$relay_audit" "$provider_audit" "$claude_provider_audit"

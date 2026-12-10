#!/usr/bin/env bash
set -euo pipefail

# Synthetic-only Linux launch boundary. This does not integrate with Rune or authenticate a real supervisor.

# Synthetic host variable used to verify the CLI container does not inherit host environment
# (the feature crate's `isolation::HOST_ENV_SENTINEL` mirrors this sentinel by omission from
# its allowlist).
export HOST_ENV_CANARY=synthetic-host-env-canary

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${CONTAINER_RUNTIME:-podman}
image=${PROBE_IMAGE:-node:22-bookworm-slim}
hacienda_image=${HACIENDA_IMAGE:-ubuntu:24.04}
binary=$(readlink -f "${OPENCODE_BIN:-$(command -v opencode)}")
: "${HACIENDA_BIN:?set HACIENDA_BIN to the local Hacienda executable}"
: "${HACIENDA_MODEL_DIR:?set HACIENDA_MODEL_DIR to the local GLiNER checkpoint directory}"
hacienda_bin=$(readlink -f "$HACIENDA_BIN")
model_dir=$(readlink -f "$HACIENDA_MODEL_DIR")
tmp=$(mktemp -d "${TMPDIR:-/tmp}/ps3-synthetic-supervisor.XXXXXX")
suffix=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
agent_net="ps3-agent-$suffix" provider_net="ps3-provider-$suffix"
relay="ps3-relay-$suffix" provider="ps3-provider-$suffix" hacienda="ps3-hacienda-$suffix"
client="ps3-client-$suffix"
token=synthetic-hacienda-probe-token
socket_pid=

cleanup() {
  local code=$?
  trap - EXIT INT TERM HUP
  if [[ -n "$socket_pid" ]]; then kill "$socket_pid" >/dev/null 2>&1 || true; wait "$socket_pid" >/dev/null 2>&1 || true; fi
  "$runtime" rm -f "$client" "$relay" "$provider" "$hacienda" >/dev/null 2>&1 || true
  "$runtime" network rm -f "$agent_net" "$provider_net" >/dev/null 2>&1 || true
  rm -rf -- "$tmp"
  echo 'cleanup: temporary supervisor, mirror, home, relay, provider, Hacienda, and networks removed'
  return "$code"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

test -x "$binary" && test -x "$hacienda_bin" && test -f "$model_dir/model.safetensors"
mkdir -p "$tmp/mirror" "$tmp/home/config" "$tmp/home/data" "$tmp/home/state" "$tmp/home/cache" "$tmp/config" "$tmp/host-only/credentials"
printf '%s\n' 'Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78' > "$tmp/mirror/fixture.txt"
printf '%s\n' 'SYNTHETIC_ORIGINAL_NOT_MOUNTED' > "$tmp/host-only/original.txt"
printf '%s\n' 'SYNTHETIC_CREDENTIAL_NOT_MOUNTED' > "$tmp/host-only/credentials/token"
node -e 'require("node:net").createServer().listen(process.argv[1])' "$tmp/host-only/host.sock" >/dev/null 2>&1 &
socket_pid=$!
for _ in $(seq 1 50); do test -S "$tmp/host-only/host.sock" && break; sleep .1; done
test -S "$tmp/host-only/host.sock"

# This identity file is only a synthetic launch marker, not an authenticated production identity.
identity="ps3-synthetic-supervisor:$suffix"
printf '%s\n' "$identity" > "$tmp/supervisor.identity"
chmod 444 "$tmp/supervisor.identity"
cp "$root/hacienda-relay.mjs" "$root/hacienda-provider.mjs" "$root/opencode-probe-proxy.mjs" "$tmp/"
cat > "$tmp/hacienda.json" <<JSON
{"auth":{"enabled":true,"resolver":"memory","static_tokens":[{"id":"probe","token":"$token","principal_id":"probe","capabilities":["documents:process"]}]},"pii":{"redaction":{"mode":"pseudonymize","key_id":"k1"},"model":{"enabled":true,"model_dir":"/models","model_id":"fastino/gliner2-privacy-filter-PII-multi"}}}
JSON
cat > "$tmp/config/opencode.json" <<'JSON'
{"$schema":"https://opencode.ai/config.json","model":"probe/probe-model","providers":{"probe":{"name":"Synthetic Hacienda relay","env":["OPENAI_API_KEY"],"package":"@opencode/ai/providers/openai-compatible","settings":{"baseURL":"http://relay:8080/v1"},"models":{"probe-model":{"modelID":"probe-model","name":"Probe model","limit":{"context":8192,"output":1024},"capabilities":{"tools":false,"input":["text"],"output":["text"]}}}}}}
JSON

"$runtime" network create --internal "$agent_net" >/dev/null
"$runtime" network create --internal "$provider_net" >/dev/null
"$runtime" run -d --rm --name "$provider" --network "$provider_net" -v "$tmp/hacienda-provider.mjs:/probe/provider.mjs:ro" --entrypoint node "$image" /probe/provider.mjs >/dev/null
provider_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$provider")
key=$(printf '07%.0s' {1..64})
"$runtime" run -d --name "$hacienda" --network "$provider_net" --network-alias hacienda \
  -e HACIENDA_PSEUDONYM_ACTIVE_KEY=k1 -e "HACIENDA_PSEUDONYM_KEY_K1=$key" \
  -v "$hacienda_bin:/usr/local/bin/hacienda:ro" -v /etc/ssl/certs:/etc/ssl/certs:ro -v "$model_dir:/models:ro" -v "$tmp/hacienda.json:/probe/hacienda.json:ro" \
  --entrypoint /usr/local/bin/hacienda "$hacienda_image" serve --config /probe/hacienda.json --bind 0.0.0.0:18787 >/dev/null
hacienda_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$hacienda")
ready=false
for _ in $(seq 1 150); do
  status=$("$runtime" run --rm --network "container:$hacienda" -e "TOKEN=$token" --entrypoint node "$image" -e 'fetch("http://127.0.0.1:18787/v1/pii/config",{headers:{authorization:"Bearer "+process.env.TOKEN},signal:AbortSignal.timeout(800)}).then(r=>process.stdout.write(String(r.status)),()=>process.stdout.write("000"))' 2>/dev/null || true)
  if [[ "$status" =~ ^[1-4][0-9][0-9]$ ]]; then ready=true; break; fi
  sleep .2
done
if [[ "$ready" != true ]]; then
  echo 'Hacienda readiness failed; CLI not launched' >&2
  "$runtime" logs "$hacienda" >&2 || true
  "$runtime" inspect "$hacienda" >&2 || true
  exit 1
fi
"$runtime" run -d --rm --name "$relay" --network "$agent_net" --network-alias relay \
  -e "PROVIDER_URL=http://$provider_ip:8182" -e "HACIENDA_URL=http://$hacienda_ip:18787" -e "HACIENDA_TOKEN=$token" \
  -v "$tmp/hacienda-relay.mjs:/probe/relay.mjs:ro" --entrypoint node "$image" /probe/relay.mjs >/dev/null
"$runtime" network connect "$provider_net" "$relay"
relay_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$agent_net\").IPAddress}}" "$relay")
for _ in $(seq 1 50); do
  if "$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit",{signal:AbortSignal.timeout(500)}).then(r=>{if(!r.ok)process.exit(1)},()=>process.exit(1))' >/dev/null 2>&1; then break; fi
  sleep .1
done
"$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit").then(r=>{if(!r.ok)process.exit(1)},()=>process.exit(1))'

cat > "$tmp/client.sh" <<'CLIENT'
set -eu
# State trace: this harness mirrors the names of the feature crate's supervisor machine
# (features/matter-supervisor); it is a trace-parity aid, not a Rune integration.
echo 'supervisor-state: idle'
test -z "${HOST_ENV_CANARY:-}" || { echo 'host env sentinel inherited into the CLI container' >&2; exit 1; }
test "${SUPERVISOR_IDENTITY:-}" = "ps3-synthetic-supervisor:${SESSION_ID:?}" &&
  test "$(cat /supervisor/identity)" = "$SUPERVISOR_IDENTITY" || { echo 'synthetic supervisor identity check failed' >&2; exit 1; }
echo 'supervisor-state: launching (identity marker present, host env sentinel absent)'
test -r /mirror/fixture.txt
! test -e /host-only/original.txt && ! test -e /host-only/credentials/token && ! test -S /host-only/host.sock
if touch /mirror/forbidden-write 2>/dev/null; then echo 'mirror writable' >&2; exit 1; fi
touch "$HOME/session-write-check"
test -w "$HOME/session-write-check"
node -e 'for(const p of process.argv.slice(1)){fetch("http://"+p,{signal:AbortSignal.timeout(600)}).then(()=>{console.error("non-relay route reachable: "+p);process.exit(1)},()=>{})}' "$PROVIDER_IP:8182" "$HACIENDA_IP:18787" "1.1.1.1"
echo 'paths: mirror=read-only home=writable original=absent credentials=absent socket=absent direct-provider=denied direct-hacienda=denied internet=denied'
echo 'supervisor-state: awaiting-hook-proof (isolated server pending readiness)'
cd /mirror
echo 'probe-cli: config-path=/config/opencode.json model=probe/probe-model'
env -i PATH="$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" OPENCODE_CONFIG=/config/opencode.json OPENCODE_PASSWORD=synthetic-private-server-password OPENCODE_SERVER_PASSWORD=synthetic-private-server-password OPENCODE_DISABLE_MODELS_FETCH=true OPENCODE_DISABLE_AUTOUPDATE=true OPENCODE_CONFIG_PROJECT_DISABLE=1 OPENAI_API_KEY=synthetic-key /usr/local/bin/opencode --print-logs --log-level trace serve --hostname 127.0.0.1 --port 4097 >/session/server.stdout 2>/session/server.stderr &
server_pid=$!
node /probe/proxy.mjs >/session/proxy.trace 2>&1 &
proxy_pid=$!
client_cleanup() {
  kill "$proxy_pid" "$server_pid" >/dev/null 2>&1 || true
  wait "$proxy_pid" "$server_pid" >/dev/null 2>&1 || true
}
trap client_cleanup EXIT INT TERM HUP
server_ready=false
for _ in $(seq 1 100); do
  if node -e 'const net=require("node:net");const connect=p=>new Promise((resolve,reject)=>{const s=net.connect(p,"127.0.0.1",()=>{s.end();resolve()});s.once("error",reject);setTimeout(()=>reject(Error("timeout")),250)});Promise.all([connect(4096),connect(4097)]).then(()=>process.exit(0),()=>process.exit(1))' >/dev/null 2>&1; then server_ready=true; break; fi
  sleep .1
done
if test "$server_ready" != true; then echo 'probe-server: readiness=failed' >&2; kill "$server_pid" >/dev/null 2>&1 || true; wait "$server_pid" >/dev/null 2>&1 || true; exit 1; fi
echo 'probe-server: readiness=loopback-http'
# The relay + Hacienda readiness checks above stand in for the hook proof; the machine's
# Protected state requires a verified privacy hook, which this harness does not provide.
echo 'supervisor-state: protected (synthetic: all in-container checks live; no real hook proof)'
set +e
env -i PATH="$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" OPENCODE_CONFIG=/config/opencode.json OPENCODE_PASSWORD=synthetic-private-server-password OPENCODE_SERVER_PASSWORD=synthetic-private-server-password OPENCODE_DISABLE_MODELS_FETCH=true OPENCODE_DISABLE_AUTOUPDATE=true OPENCODE_CONFIG_PROJECT_DISABLE=1 OPENAI_API_KEY=synthetic-key timeout --signal=TERM --kill-after=5s 90s /usr/local/bin/opencode run --server http://127.0.0.1:4096 --auto --print-logs --log-level trace --model probe/probe-model --format json 'Summarize Jean Dupont (jean.dupont@example.test, +33 6 12 34 56 78).' >/dev/null 2>/session/opencode.trace
cli_status=$?
set -e
kill "$server_pid" >/dev/null 2>&1 || true
wait "$server_pid" >/dev/null 2>&1 || true
kill "$proxy_pid" >/dev/null 2>&1 || true
wait "$proxy_pid" >/dev/null 2>&1 || true
node -e 'const fs=require("node:fs");for(const line of fs.readFileSync("/session/proxy.trace","utf8").split("\n"))if(line.startsWith("probe-request ")||line.startsWith("probe-response ")||line.startsWith("probe-sse "))console.log(line);let errors=0;for(const f of ["/session/server.stdout","/session/server.stderr","/session/opencode.trace"]){let s="";try{s=fs.readFileSync(f,"utf8")}catch{}for(const line of s.split("\n")){const r=line.match(/http.method=([^ ]+).*?http.url=([^ ]+)/);if(r){const status=line.match(/http.status=([0-9]+)/);console.log(`probe-http: ${r[1]} ${r[2]}${status?` status=${status[1]}`:""}`)}const e=line.match(/event.type=([^ ]+)/);if(e)console.log(`probe-event: ${e[1]}`);if(line.includes("level=ERROR"))errors++;if(line.includes("spawning process")||line.includes("cli starting"))console.log("probe-server: child process lifecycle observed")}}console.log(`probe-cli: exit=${process.argv[1]} error-log-lines=${errors}`)' "$cli_status"
exit "$cli_status"
CLIENT

set +e
"$runtime" run --rm --name "$client" --network "$agent_net" --add-host "relay:$relay_ip" --pid=private --read-only --cap-drop=all --security-opt=no-new-privileges --pids-limit=96 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
  -e "SESSION_ID=$suffix" -e "SUPERVISOR_IDENTITY=$identity" -e "PROVIDER_IP=$provider_ip" -e "HACIENDA_IP=$hacienda_ip" \
  -e HOME=/session -e XDG_CONFIG_HOME=/session/config -e XDG_DATA_HOME=/session/data -e XDG_STATE_HOME=/session/state -e XDG_CACHE_HOME=/session/cache \
  -v "$binary:/usr/local/bin/opencode:ro" -v "$tmp/config:/config:ro" -v "$tmp/mirror:/mirror:ro" -v "$tmp/home:/session:rw" -v "$tmp/supervisor.identity:/supervisor/identity:ro" -v "$tmp/opencode-probe-proxy.mjs:/probe/proxy.mjs:ro" -v "$tmp/client.sh:/client.sh:ro" \
  --entrypoint sh "$image" /client.sh
cli_status=$?
set -e
audit=$("$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit").then(r=>r.json()).then(x=>console.log(JSON.stringify({requests:x.requests,haciendaCalls:x.haciendaCalls,redactionErrors:x.redactionErrors,transformed:x.transformed})))' 2>/dev/null || echo unavailable)
printf 'probe-audit-before-outage: %s\n' "$audit"
test "$cli_status" -eq 0

before=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(String(x.requests)))')
"$runtime" stop --time 0 "$hacienda" >/dev/null
offline=$("$runtime" run --rm --network "$agent_net" -e "RELAY_URL=http://$relay_ip:8080" --entrypoint node "$image" -e 'fetch(process.env.RELAY_URL+"/v1/chat/completions",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({model:"probe-model",messages:[{role:"user",content:"Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78"}]}),signal:AbortSignal.timeout(20000)}).then(r=>process.stdout.write(String(r.status)),()=>process.stdout.write("000"))')
after=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(String(x.requests)))')
printf 'cli_exit=%s hacienda_offline_status=%s provider_requests_before=%s provider_requests_after=%s\n' "$cli_status" "$offline" "$before" "$after"
test "$offline" = 502 && test "$before" = "$after"
"$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>{console.log("provider="+JSON.stringify(x));if(x.requests<1||x.rawCanaries!==0||x.pseudonymTokens<1)process.exit(1)})'
kill "$socket_pid" >/dev/null 2>&1 || true
wait "$socket_pid" >/dev/null 2>&1 || true

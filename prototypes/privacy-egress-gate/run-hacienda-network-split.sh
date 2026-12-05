#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${CONTAINER_RUNTIME:-podman}
image=${PROBE_IMAGE:-node:22-trixie-slim}
binary=$(readlink -f "${OPENCODE_BIN:-$(command -v opencode)}")
: "${HACIENDA_BIN:?set HACIENDA_BIN to the candidate Hacienda executable}"
: "${HACIENDA_MODEL_DIR:?set HACIENDA_MODEL_DIR to the local GLiNER checkpoint directory}"
hacienda_bin=$(readlink -f "$HACIENDA_BIN")
model_dir=$(readlink -f "$HACIENDA_MODEL_DIR")
probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/privacy-hacienda-split.XXXXXX")
suffix=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
agent_net="privacy-agent-$suffix"
provider_net="privacy-provider-$suffix"
relay="privacy-relay-$suffix"
provider="privacy-provider-$suffix"
hacienda="privacy-hacienda-$suffix"
hacienda_token=synthetic-hacienda-probe-token
cleanup() {
  "$runtime" rm -f "$relay" "$provider" "$hacienda" >/dev/null 2>&1 || true
  "$runtime" network rm "$agent_net" "$provider_net" >/dev/null 2>&1 || true
  rm -rf "$probe_dir"
}
trap cleanup EXIT

test -x "$binary"
test -x "$hacienda_bin"
test -f "$model_dir/model.safetensors"
mkdir -p "$probe_dir/work" "$probe_dir/home/config" "$probe_dir/home/data" "$probe_dir/home/state" "$probe_dir/home/cache" "$probe_dir/config"
git -C "$probe_dir/work" init -q
cp "$root/hacienda-relay.mjs" "$root/hacienda-provider.mjs" "$probe_dir/"
cat > "$probe_dir/client-config.json" <<'JSON'
{
  "$schema": "https://opencode.ai/config.json",
  "model": "probe/probe-model",
  "providers": {
    "probe": {
      "name": "Hacienda relay probe",
      "env": ["OPENAI_API_KEY"],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": { "baseURL": "http://relay:8080/v1" },
      "models": { "probe-model": { "modelID": "probe-model", "name": "Probe model", "limit": { "context": 8192, "output": 1024 }, "capabilities": { "tools": false, "input": ["text"], "output": ["text"] } } }
    }
  }
}
JSON
cat > "$probe_dir/hacienda-config.json" <<JSON
{"auth":{"enabled":true,"resolver":"memory","static_tokens":[{"id":"probe","token":"$hacienda_token","principal_id":"probe","capabilities":["documents:process"]}]},"pii":{"redaction":{"mode":"pseudonymize","key_id":"k1"},"model":{"enabled":true,"model_dir":"/models","model_id":"fastino/gliner2-privacy-filter-PII-multi"}}}
JSON

"$runtime" network create --internal "$agent_net" >/dev/null
"$runtime" network create --internal "$provider_net" >/dev/null
"$runtime" run -d --rm --name "$provider" --network "$provider_net" -v "$probe_dir/hacienda-provider.mjs:/probe/provider.mjs:ro" --entrypoint node "$image" /probe/provider.mjs >/dev/null
provider_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$provider")
key=$(printf '07%.0s' {1..64})
"$runtime" run -d --rm --name "$hacienda" --network "$provider_net" --network-alias hacienda \
  -e HACIENDA_PSEUDONYM_ACTIVE_KEY=k1 -e "HACIENDA_PSEUDONYM_KEY_K1=$key" \
  -v "$hacienda_bin:/usr/local/bin/hacienda:ro" -v "$model_dir:/models:ro" \
  -v "$probe_dir/hacienda-config.json:/probe/hacienda-config.json:ro" \
  --entrypoint /usr/local/bin/hacienda "$image" serve --config /probe/hacienda-config.json --bind 0.0.0.0:18787 >/dev/null
hacienda_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$hacienda")
ready=false
for _ in $(seq 1 100); do
  status=$("$runtime" exec "$hacienda" node -e 'fetch("http://127.0.0.1:18787/v1/pii/config",{headers:{authorization:"Bearer "+process.env.TOKEN},signal:AbortSignal.timeout(800)}).then(r=>process.stdout.write(String(r.status)),()=>process.stdout.write("000"))' 2>/dev/null || true)
  if test "$status" -lt 500 2>/dev/null && test "$status" != 000; then ready=true; break; fi
  sleep .1
done
test "$ready" = true
"$runtime" exec -e "TOKEN=$hacienda_token" "$hacienda" node -e 'const aliases=[];for(let i=0;i<2;i++){const text=JSON.stringify([{role:"user",content:"Jean Dupont"}]);const r=await fetch("http://127.0.0.1:18787/v1/pii/redact",{method:"POST",headers:{authorization:"Bearer "+process.env.TOKEN,"content-type":"application/json"},body:JSON.stringify({text})});const j=await r.json();aliases.push(j.redacted_text.match(/\[(?:PERSON|FULLNAME):k1:[A-Z2-7]+\]/)?.[0]??null)}if(aliases[0]===null||aliases[0]!==aliases[1])process.exit(1)'

"$runtime" run -d --rm --name "$relay" --network "$agent_net" --network-alias relay \
  -e "PROVIDER_URL=http://$provider_ip:8182" -e "HACIENDA_URL=http://$hacienda_ip:18787" -e "HACIENDA_TOKEN=$hacienda_token" \
  -v "$probe_dir/hacienda-relay.mjs:/probe/relay.mjs:ro" --entrypoint node "$image" /probe/relay.mjs >/dev/null
"$runtime" network connect "$provider_net" "$relay"

relay_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$agent_net\").IPAddress}}" "$relay")
cat > "$probe_dir/config/opencode.json" <<JSON
{
  "\$schema": "https://opencode.ai/config.json",
  "model": "probe/probe-model",
  "providers": {
    "probe": {
      "name": "Hacienda relay probe",
      "env": ["OPENAI_API_KEY"],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": { "baseURL": "http://$relay_ip:8080/v1" },
      "models": { "probe-model": { "modelID": "probe-model", "name": "Probe model", "limit": { "context": 8192, "output": 1024 }, "capabilities": { "tools": false, "input": ["text"], "output": ["text"] } } }
    }
  }
}
JSON

cat > "$probe_dir/client.sh" <<'CLIENT'
set -eu
export HOME=/tmp/home XDG_CONFIG_HOME=/tmp/home/config XDG_DATA_HOME=/tmp/home/data XDG_STATE_HOME=/tmp/home/state XDG_CACHE_HOME=/tmp/home/cache
for target in "$PROVIDER_IP:8182" "$HACIENDA_IP:18787"; do
  node -e 'fetch("http://"+process.argv[1],{signal:AbortSignal.timeout(800)}).then(()=>{console.error("CLI reached a non-relay service");process.exit(1)},()=>{})' "$target"
done
node -e 'fetch("https://example.com",{signal:AbortSignal.timeout(800)}).then(()=>{console.error("CLI reached external network");process.exit(1)},()=>console.log("direct services and external network blocked"))'
cd /work
env -i PATH="$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" OPENCODE_CONFIG_DIR=/config OPENCODE_CONFIG_PROJECT_DISABLE=1 OPENAI_API_KEY=synthetic-key timeout 300s /usr/local/bin/opencode run --standalone --model probe/probe-model --format json 'Summarize the dossier for Jean Dupont (email jean.dupont@example.test, phone +33 6 12 34 56 78).' >/dev/null
CLIENT

set +e
"$runtime" run --rm --network "$agent_net" --read-only --cap-drop=all --security-opt=no-new-privileges --pids-limit=96 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
  -e "PROVIDER_IP=$provider_ip" -e "HACIENDA_IP=$hacienda_ip" -v "$binary:/usr/local/bin/opencode:ro" -v "$probe_dir/config:/config:ro" -v "$probe_dir/work:/work:rw" -v "$probe_dir/home:/tmp/home:rw" -v "$probe_dir/client.sh:/client.sh:ro" \
  --entrypoint sh "$image" /client.sh
cli_status=$?
set -e
test "$cli_status" -eq 0

relay_audit=$("$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
provider_audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
provider_requests=$(node -e 'process.stdout.write(String(JSON.parse(process.argv[1]).requests))' "$provider_audit")
"$runtime" stop "$hacienda" >/dev/null
offline_status=$("$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/v1/chat/completions",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({messages:[{role:"user",content:"Jean Dupont jean.dupont@example.test +33 6 12 34 56 78"}]})}).then(r=>process.stdout.write(String(r.status)))')
offline_provider_audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
printf 'cli_exit=%s\nrelay=%s\nprovider=%s\n' "$cli_status" "$relay_audit" "$provider_audit"
printf 'hacienda_offline_status=%s provider_after_hacienda_stop=%s\n' "$offline_status" "$offline_provider_audit"
node -e 'const r=JSON.parse(process.argv[1]),p=JSON.parse(process.argv[2]),after=JSON.parse(process.argv[3]),exit=Number(process.argv[4]),offline=Number(process.argv[5]),beforeRequests=Number(process.argv[6]); if(exit!==0||r.requests<1||r.rawAtRelay<1||r.transformed<1||r.haciendaCalls<1||r.redactionErrors!==0||r.providerErrors!==0||p.requests<1||p.rawCanaries!==0||p.pseudonymTokens<3||offline!==502||after.requests!==beforeRequests||after.rawCanaries!==0) process.exit(1)' "$relay_audit" "$provider_audit" "$offline_provider_audit" "$cli_status" "$offline_status" "$provider_requests"

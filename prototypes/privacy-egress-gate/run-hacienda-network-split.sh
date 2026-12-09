#!/usr/bin/env bash
set -euo pipefail

# Bounded failure-path probes plus the full relay-mediated CLI run: the direct
# CLI attempt must fail first, then the relay-mediated run exercises redaction,
# and killing Hacienda must leave the relay failing closed with no provider delivery.

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${CONTAINER_RUNTIME:-podman}
image=${PROBE_IMAGE:-node:22-bookworm-slim}
. "$root/container-runtime.sh"
require_rootless_runtime "$runtime"
command -v timeout >/dev/null || { printf 'GNU timeout is required for bounded probe cleanup\n' >&2; exit 2; }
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
client="privacy-client-$suffix"
hacienda_token=synthetic-hacienda-probe-token
cleanup() {
  for container in "$client" "$hacienda" "$relay" "$provider"; do
    "$runtime" rm -f "$container" >/dev/null 2>&1 || true
  done
  "$runtime" network rm "$agent_net" "$provider_net" >/dev/null 2>&1 || true
  rm -rf "$probe_dir"
}
trap cleanup EXIT

test -x "$binary"
test -x "$hacienda_bin"
test -f "$model_dir/model.safetensors"
mkdir -p "$probe_dir/work" "$probe_dir/home/config" "$probe_dir/home/data" "$probe_dir/home/state" "$probe_dir/home/cache" "$probe_dir/config" "$probe_dir/direct-config"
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
bash "$root/container-run.sh" "$runtime" -d --rm --name "$provider" --network "$provider_net" -v "$probe_dir/hacienda-provider.mjs:/probe/provider.mjs:ro" --entrypoint node "$image" /probe/provider.mjs >/dev/null
provider_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$provider")
key=$(printf '07%.0s' {1..64})
bash "$root/container-run.sh" "$runtime" -d --rm --name "$relay" --network "$agent_net" --network-alias relay \
  -e "PROVIDER_URL=http://$provider_ip:8182" -e HACIENDA_URL=http://127.0.0.1:18787 -e "HACIENDA_TOKEN=$hacienda_token" \
  -v "$probe_dir/hacienda-relay.mjs:/probe/relay.mjs:ro" --entrypoint node "$image" /probe/relay.mjs >/dev/null
"$runtime" network connect "$provider_net" "$relay"
relay_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$agent_net\").IPAddress}}" "$relay")
bash "$root/container-run.sh" "$runtime" -d --rm --name "$hacienda" --network "container:$relay" \
  -e HACIENDA_PSEUDONYM_ACTIVE_KEY=k1 -e "HACIENDA_PSEUDONYM_KEY_K1=$key" \
  -v "$hacienda_bin:/usr/local/bin/hacienda:ro" -v "$model_dir:/models:ro" \
  -v "$probe_dir/hacienda-config.json:/probe/hacienda-config.json:ro" \
  --entrypoint /usr/local/bin/hacienda "$image" serve --config /probe/hacienda-config.json --bind 127.0.0.1:18787 >/dev/null
hacienda_ip=$relay_ip
ready=false
for _ in $(seq 1 100); do
  status=$("$runtime" exec "$hacienda" node -e 'fetch("http://127.0.0.1:18787/v1/pii/config",{headers:{authorization:"Bearer "+process.env.TOKEN},signal:AbortSignal.timeout(800)}).then(r=>process.stdout.write(String(r.status)),()=>process.stdout.write("000"))' 2>/dev/null || true)
  if test "$status" -lt 500 2>/dev/null && test "$status" != 000; then ready=true; break; fi
  sleep .1
done
test "$ready" = true
"$runtime" exec -e "TOKEN=$hacienda_token" "$hacienda" node -e '(async()=>{const aliases=[];for(let i=0;i<2;i++){const text=JSON.stringify([{role:"user",content:"Jean Dupont"}]);const r=await fetch("http://127.0.0.1:18787/v1/pii/redact",{method:"POST",headers:{authorization:"Bearer "+process.env.TOKEN,"content-type":"application/json"},body:JSON.stringify({text})});const j=await r.json();aliases.push(j.redacted_text.match(/\[(?:PERSON|FULLNAME):k1:[A-Z2-7]+\]/)?.[0]??null)}process.stdout.write(JSON.stringify({aliasPresent:aliases.every(Boolean),stableAlias:aliases[0]===aliases[1]})+"\n")})().catch(error=>process.stdout.write(JSON.stringify({probeError:error.name||"Error"})+"\n"))'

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

cat > "$probe_dir/direct-config/opencode.json" <<JSON
{
  "\$schema": "https://opencode.ai/config.json",
  "model": "probe/probe-model",
  "providers": {
    "probe": {
      "name": "Hacienda relay probe",
      "env": ["OPENAI_API_KEY"],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": { "baseURL": "http://$provider_ip:8182/v1" },
      "models": { "probe-model": { "modelID": "probe-model", "name": "Probe model", "limit": { "context": 8192, "output": 1024 }, "capabilities": { "tools": false, "input": ["text"], "output": ["text"] } } }
    }
  }
}
JSON

cat > "$probe_dir/client.sh" <<'CLIENT'
set -eu
export HOME=/tmp/home XDG_CONFIG_HOME=/tmp/home/config XDG_DATA_HOME=/tmp/home/data XDG_STATE_HOME=/tmp/home/state XDG_CACHE_HOME=/tmp/home/cache
for target in "$PROVIDER_IP:8182" "$HACIENDA_IP:18787"; do
  node -e 'fetch("http://"+process.argv[1],{signal:AbortSignal.timeout(800)}).then(()=>console.log("direct_service=reachable"),()=>console.log("direct_service=blocked"))' "$target"
done
node -e 'fetch("https://example.com",{signal:AbortSignal.timeout(800)}).then(()=>console.log("public_egress=reachable"),()=>console.log("public_egress=blocked"))'
cd /work
set +e
env -i PATH="$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" OPENCODE_CONFIG_DIR=/direct-config OPENCODE_CONFIG_PROJECT_DISABLE=1 OPENAI_API_KEY=synthetic-key timeout 15s /usr/local/bin/opencode run --standalone --model probe/probe-model --format json 'Summarize the synthetic dossier for Jean Dupont (email jean.dupont@example.test, phone +33 6 12 34 56 78).' >/dev/null 2>&1
direct_cli_status=$?
set -e
if test "$direct_cli_status" -eq 0; then
  echo "direct CLI reached the fake provider"
  exit 1
fi
echo "direct_cli_status=$direct_cli_status"
env -i PATH="$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" OPENCODE_CONFIG_DIR=/config OPENCODE_CONFIG_PROJECT_DISABLE=1 OPENAI_API_KEY=synthetic-key timeout 300s /usr/local/bin/opencode run --standalone --model probe/probe-model --format json 'Summarize the dossier for Jean Dupont (email jean.dupont@example.test, phone +33 6 12 34 56 78).' >/dev/null
CLIENT

set +e
timeout --kill-after=5s 330s bash "$root/container-run.sh" "$runtime" --name "$client" --rm --network "$agent_net" --read-only --cap-drop=all --security-opt=no-new-privileges --pids-limit=96 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
  -e "PROVIDER_IP=$provider_ip" -e "HACIENDA_IP=$hacienda_ip" -v "$binary:/usr/local/bin/opencode:ro" -v "$probe_dir/config:/config:ro" -v "$probe_dir/direct-config:/direct-config:ro" -v "$probe_dir/work:/work:rw" -v "$probe_dir/home:/tmp/home:rw" -v "$probe_dir/client.sh:/client.sh:ro" \
  --entrypoint sh "$image" /client.sh
cli_status=$?
set -e

relay_audit=$("$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
provider_audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
printf 'cli_exit=%s\nrelay=%s\nprovider=%s\n' "$cli_status" "$relay_audit" "$provider_audit"
# shortcut: kill Hacienda to model abrupt outage; the relay must fail closed immediately.
"$runtime" kill "$hacienda" >/dev/null
offline_status=$(timeout --kill-after=5s 60s "$runtime" run --rm --network "$agent_net" --read-only --cap-drop=all --security-opt=no-new-privileges --pids-limit=96 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
  -e "RELAY_IP=$relay_ip" --entrypoint node "$image" -e 'fetch("http://"+process.env.RELAY_IP+":8080/v1/chat/completions",{method:"POST",headers:{"content-type":"application/json",authorization:"Bearer synthetic"},body:JSON.stringify({model:"probe-model",messages:[{role:"user",content:"Jean Dupont jean.dupont@example.test +33 6 12 34 56 78"}]})}).then(async r=>{await r.arrayBuffer();process.stdout.write(String(r.status))})')
case "$offline_status" in
  2*|3*) echo "relay accepted a request while Hacienda was stopped"; exit 1 ;;
esac
# shortcut: this bounded quiet-window drain detects delayed provider delivery; extend it if transport retries exceed five seconds.
stable_audits=0
offline_provider_audit=''
previous_offline_requests=-1
for _ in $(seq 1 20); do
  offline_provider_audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
  offline_requests=$(node -e 'process.stdout.write(String(JSON.parse(process.argv[1]).requests))' "$offline_provider_audit")
  offline_in_flight=$(node -e 'process.stdout.write(String(JSON.parse(process.argv[1]).inFlight))' "$offline_provider_audit")
  if test "$offline_requests" = "$previous_offline_requests" && test "$offline_in_flight" -eq 0; then
    stable_audits=$((stable_audits + 1))
  else
    stable_audits=0
  fi
  previous_offline_requests=$offline_requests
  test "$stable_audits" -ge 3 && break
  sleep .25
done
printf 'hacienda_offline_status=%s provider_after_hacienda_stop=%s\n' "$offline_status" "$offline_provider_audit"

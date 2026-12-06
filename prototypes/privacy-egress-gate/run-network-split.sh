#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${CONTAINER_RUNTIME:-podman}
image=${PROBE_IMAGE:-node:22-bookworm-slim}
. "$root/container-runtime.sh"
require_rootless_runtime "$runtime"
command -v timeout >/dev/null || { printf 'GNU timeout is required for bounded probe cleanup\n' >&2; exit 2; }
binary=$(readlink -f "${OPENCODE_BIN:-$(command -v opencode)}")
probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/privacy-egress-split.XXXXXX")
suffix=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
agent_net="privacy-agent-$suffix"
provider_net="privacy-provider-$suffix"
relay="privacy-relay-$suffix"
provider="privacy-provider-$suffix"
client="privacy-client-$suffix"
cleanup() {
  for container in "$client" "$relay" "$provider"; do
    "$runtime" rm -f "$container" >/dev/null 2>&1 || true
  done
  "$runtime" network rm "$agent_net" "$provider_net" >/dev/null 2>&1 || true
  rm -rf "$probe_dir"
}
trap cleanup EXIT

mkdir -p "$probe_dir/work" "$probe_dir/home/config" "$probe_dir/home/data" "$probe_dir/home/state" "$probe_dir/home/cache" "$probe_dir/config"
git -C "$probe_dir/work" init -q
cp "$root/network-relay.mjs" "$root/network-provider.mjs" "$probe_dir/"

"$runtime" network create --internal "$agent_net" >/dev/null
"$runtime" network create --internal "$provider_net" >/dev/null
bash "$root/container-run.sh" "$runtime" -d --rm --name "$provider" --network "$provider_net" -v "$probe_dir/network-provider.mjs:/probe/provider.mjs:ro" --entrypoint node "$image" /probe/provider.mjs >/dev/null
provider_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$provider_net\").IPAddress}}" "$provider")
bash "$root/container-run.sh" "$runtime" -d --rm --name "$relay" --network "$agent_net" --network-alias relay -e "PROVIDER_URL=http://$provider_ip:8182" -v "$probe_dir/network-relay.mjs:/probe/relay.mjs:ro" --entrypoint node "$image" /probe/relay.mjs >/dev/null
"$runtime" network connect "$provider_net" "$relay"

relay_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$agent_net\").IPAddress}}" "$relay")
cat > "$probe_dir/config/opencode.json" <<JSON
{
  "\$schema": "https://opencode.ai/config.json",
  "model": "probe/probe-model",
  "providers": {
    "probe": {
      "name": "Isolated relay probe",
      "env": ["OPENAI_API_KEY"],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": { "baseURL": "http://$relay_ip:8080/v1" },
      "models": { "probe-model": { "modelID": "probe-model", "name": "Probe model", "limit": { "context": 8192, "output": 1024 }, "capabilities": { "tools": false, "input": ["text"], "output": ["text"] } } }
    }
  }
}
JSON

for _ in $(seq 1 50); do
  if "$runtime" exec "$relay" node -e 'fetch(process.env.PROVIDER_URL+"/audit").then(r=>{if(!r.ok)process.exit(1)}).catch(()=>process.exit(1))' >/dev/null 2>&1; then break; fi
  sleep .1
done

cat > "$probe_dir/client.sh" <<'CLIENT'
set -eu
export HOME=/tmp/home XDG_CONFIG_HOME=/tmp/home/config XDG_DATA_HOME=/tmp/home/data XDG_STATE_HOME=/tmp/home/state XDG_CACHE_HOME=/tmp/home/cache
node -e 'fetch("http://"+process.env.PROVIDER_IP+":8182/audit",{signal:AbortSignal.timeout(800)}).then(()=>console.log("direct_provider_network=reachable"),()=>console.log("direct_provider_network=blocked"))'
node -e 'fetch("https://example.com",{signal:AbortSignal.timeout(800)}).then(()=>console.log("public_egress=reachable"),()=>console.log("public_egress=blocked"))'
cd /work
env -i PATH="$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" OPENCODE_CONFIG_DIR=/config OPENCODE_CONFIG_PROJECT_DISABLE=1 OPENAI_API_KEY=synthetic-key timeout 120s /usr/local/bin/opencode run --standalone --model probe/probe-model --format json 'Summarize RAW_CANARY_PERSON.' >/dev/null
CLIENT

set +e
timeout --kill-after=5s 150s bash "$root/container-run.sh" "$runtime" --name "$client" --rm --network "$agent_net" --read-only --cap-drop=all --security-opt=no-new-privileges --pids-limit=96 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
  -e "PROVIDER_IP=$provider_ip" -v "$binary:/usr/local/bin/opencode:ro" -v "$probe_dir/config:/config:ro" -v "$probe_dir/work:/work:rw" -v "$probe_dir/home:/tmp/home:rw" -v "$probe_dir/client.sh:/client.sh:ro" \
  --entrypoint sh "$image" /client.sh
cli_status=$?
set -e

relay_audit=$("$runtime" exec "$relay" node -e 'fetch("http://127.0.0.1:8080/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
provider_audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
printf 'cli_exit=%s\nrelay=%s\nprovider=%s\n' "$cli_status" "$relay_audit" "$provider_audit"

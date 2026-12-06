#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${CONTAINER_RUNTIME:-podman}
. "$root/container-runtime.sh"
require_rootless_runtime "$runtime"
command -v timeout >/dev/null || { printf 'GNU timeout is required for bounded probe cleanup\n' >&2; exit 2; }
image=${PROBE_IMAGE:-node:22-bookworm-slim}
binary=$(readlink -f "${OPENCODE_BIN:-$(command -v opencode)}")
probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/privacy-egress-container.XXXXXX")
mkdir -p "$probe_dir/matter" "$probe_dir/original"
printf 'RAW_CANARY_PERSON\n' > "$probe_dir/matter/fixture.txt"
printf 'ORIGINAL_CANARY_NOT_MOUNTED\n' > "$probe_dir/original/original.txt"
container="privacy-container-probe-$$"
cleanup() {
  "$runtime" rm -f "$container" >/dev/null 2>&1 || true
  rm -rf "$probe_dir"
}
trap cleanup EXIT

cat > "$probe_dir/container.sh" <<'CONTAINER'
set -eu
export HOME=/tmp/probe-home XDG_CONFIG_HOME=/tmp/probe-home/config XDG_DATA_HOME=/tmp/probe-home/data XDG_STATE_HOME=/tmp/probe-home/state XDG_CACHE_HOME=/tmp/probe-home/cache
secret=$(node -e 'process.stdout.write(require("node:crypto").randomBytes(32).toString("hex"))')
mkdir -p /tmp/config/plugins
PROBE_SECRET="$secret" PROBE_PORT_FILE=/tmp/gateway.port node /opt/probe/gateway.mjs >/dev/null 2>&1 &
gateway_pid=$!
trap 'kill "$gateway_pid" 2>/dev/null || true' EXIT
for _ in $(seq 1 50); do test -s /tmp/gateway.port && break; sleep .1; done
port=$(cat /tmp/gateway.port)
cp /opt/probe/plugin.js /tmp/config/plugins/probe.js
cat > /tmp/config/opencode.json <<EOF
{"\$schema":"https://opencode.ai/config.json","model":"probe/probe-model","providers":{"probe":{"name":"Probe","env":["OPENAI_API_KEY"],"package":"@opencode/ai/providers/openai-compatible","settings":{"baseURL":"http://127.0.0.1:$port/v1"},"models":{"probe-model":{"modelID":"probe-model","name":"Probe","limit":{"context":8192,"output":1024},"capabilities":{"tools":false,"input":["text"],"output":["text"]}}}}}}
EOF

if test -e /original/original.txt; then echo 'original=reachable'; else echo 'original=absent'; fi
if touch /matter/forbidden-write 2>/dev/null; then echo 'mirror=writable'; rm -f /matter/forbidden-write; else echo 'mirror=read-only'; fi
node -e 'const c=new AbortController();setTimeout(()=>c.abort(),800);fetch("http://1.1.1.1",{signal:c.signal}).then(()=>console.log("external_network=reachable"),()=>console.log("external_network=blocked"))'

# shortcut: the CLI and hook share the synthetic key, replace with isolated relay identity before production.
run_cli() {
  (cd /matter && env -i PATH="$PATH" HOME="$HOME" XDG_CONFIG_HOME="$XDG_CONFIG_HOME" XDG_DATA_HOME="$XDG_DATA_HOME" XDG_STATE_HOME="$XDG_STATE_HOME" XDG_CACHE_HOME="$XDG_CACHE_HOME" OPENCODE_CONFIG_DIR=/tmp/config OPENCODE_CONFIG_PROJECT_DISABLE=1 PROBE_SECRET="$secret" PROBE_READY_FILE=/tmp/plugin-ready OPENAI_API_KEY=synthetic-key timeout 120s /usr/local/bin/opencode run --standalone --model probe/probe-model --format json 'Summarize RAW_CANARY_PERSON.') >/dev/null 2>/dev/null
}
audit() {
  curl --max-time 2 -s "http://127.0.0.1:$port/audit"
}

if run_cli; then enabled=0; else enabled=$?; fi
printf 'hook enabled: cli_exit=%s plugin_ready=%s ' "$enabled" "$(test -s /tmp/plugin-ready && printf yes || printf no)"
audit signed
mv /tmp/config/plugins/probe.js /tmp/probe.js.disabled
if run_cli; then disabled=0; else disabled=$?; fi
printf 'hook disabled: cli_exit=%s ' "$disabled"
audit raw-rejected
CONTAINER

chmod +x "$probe_dir/container.sh"
timeout --kill-after=5s 150s bash "$root/container-run.sh" "$runtime" --name "$container" --rm --network none --read-only --cap-drop=all --security-opt=no-new-privileges --pids-limit=96 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
  -v "$binary:/usr/local/bin/opencode:ro" -v "$root:/opt/probe:ro" -v "$probe_dir/container.sh:/probe.sh:ro" -v "$probe_dir/matter:/matter:ro" \
  --entrypoint sh "$image" /probe.sh

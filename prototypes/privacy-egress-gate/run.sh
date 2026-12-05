#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
probe_dir=$(mktemp -d "${TMPDIR:-/tmp}/privacy-egress-gate.XXXXXX")
secret=$(node -e 'process.stdout.write(require("node:crypto").randomBytes(32).toString("hex"))')
mkdir -p "$probe_dir/home" "$probe_dir/config/plugins" "$probe_dir/work"
git -C "$probe_dir/work" init -q
cp "$root/plugin.js" "$probe_dir/config/plugins/probe.js"
cp "$root/gateway.mjs" "$probe_dir/gateway.mjs"
gateway_pid=''
cleanup() {
  test -z "$gateway_pid" || kill "$gateway_pid" 2>/dev/null || true
  rm -rf "$probe_dir"
}
trap cleanup EXIT

PROBE_SECRET="$secret" PROBE_PORT_FILE="$probe_dir/gateway.port" node "$probe_dir/gateway.mjs" >"$probe_dir/gateway.log" 2>&1 &
gateway_pid=$!
for _ in $(seq 1 50); do test -s "$probe_dir/gateway.port" && break; sleep 0.1; done
port=$(cat "$probe_dir/gateway.port")

cat > "$probe_dir/config/opencode.json" <<JSON
{
  "\$schema": "https://opencode.ai/config.json",
  "model": "probe/probe-model",
  "providers": {
    "probe": {
      "name": "Local probe",
      "env": ["OPENAI_API_KEY"],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": { "baseURL": "http://127.0.0.1:$port/v1" },
      "models": { "probe-model": { "name": "Probe model" } }
    }
  }
}
JSON

run_cli() {
  (cd "$probe_dir/work" && env -i PATH="$PATH" HOME="$probe_dir/home" \
    XDG_CONFIG_HOME="$probe_dir/home/config" XDG_DATA_HOME="$probe_dir/home/data" \
    XDG_STATE_HOME="$probe_dir/home/state" XDG_CACHE_HOME="$probe_dir/home/cache" \
    OPENCODE_CONFIG_DIR="$probe_dir/config" OPENCODE_CONFIG_PROJECT_DISABLE=1 \
    PROBE_SECRET="$secret" PROBE_READY_FILE="$probe_dir/plugin-ready" \
    OPENAI_API_KEY=synthetic-key opencode run --standalone --model probe/probe-model --format json "$1" \
    >"$probe_dir/run.out" 2>"$probe_dir/run.err")
}

set +e
run_cli 'Summarize RAW_CANARY_PERSON in one sentence.'
enabled_status=$?
set -e
enabled=$(curl --max-time 2 -s "http://127.0.0.1:$port/audit")
node -e 'const x=JSON.parse(process.argv[1]); if(x.accepted<1 || x.rawAccepted!==0) process.exit(1)' "$enabled"
printf 'hook enabled: cli_exit=%s gate=%s plugin_ready=' "$enabled_status" "$enabled"
test -s "$probe_dir/plugin-ready" && printf 'yes\n' || printf 'no\n'

mv "$probe_dir/config/plugins/probe.js" "$probe_dir/probe.js.disabled"
set +e
run_cli 'Summarize RAW_CANARY_PERSON in one sentence.'
disabled_status=$?
set -e
disabled=$(curl --max-time 2 -s "http://127.0.0.1:$port/audit")
node -e 'const x=JSON.parse(process.argv[1]); if(x.rejected<1 || x.rawRejected<1 || x.rawAccepted!==0) process.exit(1)' "$disabled"
printf 'hook disabled: cli_exit=%s gate=%s\n' "$disabled_status" "$disabled"

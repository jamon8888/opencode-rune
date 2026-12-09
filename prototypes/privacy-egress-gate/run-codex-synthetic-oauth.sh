#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${CONTAINER_RUNTIME:-podman}
image=${PROBE_IMAGE:-node:22-bookworm-slim}
. "$root/container-runtime.sh"
require_rootless_runtime "$runtime"
command -v timeout >/dev/null || { printf 'GNU timeout is required for bounded probe cleanup\n' >&2; exit 2; }
codex_dir=$(readlink -f "${CODEX_PACKAGE_DIR:-$(npm root -g)/@openai/codex}")
test -d "$codex_dir" || { printf 'set CODEX_PACKAGE_DIR to the installed Codex package\n' >&2; exit 2; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/codex-synthetic-oauth.XXXXXX")
suffix=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
network="codex-oauth-probe-$suffix"
provider="codex-oauth-provider-$suffix"
client="codex-oauth-client-$suffix"
cleanup() {
  for container in "$client" "$provider"; do
    "$runtime" rm -f "$container" >/dev/null 2>&1 || true
  done
  "$runtime" network rm "$network" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT

mkdir -p "$tmp/codex-home" "$tmp/work"
git -C "$tmp/work" init -q
node - "$tmp/codex-home/auth.json" <<'NODE'
const fs = require("node:fs")
const payload = Buffer.from(JSON.stringify({ exp: Math.floor(Date.now() / 1000) + 86400, "https://api.openai.com/auth": { chatgpt_account_id: "synthetic-account", chatgpt_user_id: "synthetic-user", chatgpt_plan_type: "plus" } })).toString("base64url")
const jwt = `eyJhbGciOiJub25lIn0.${payload}.synthetic-signature`
fs.writeFileSync(process.argv[2], JSON.stringify({ auth_mode: "chatgpt", tokens: { id_token: jwt, access_token: jwt, refresh_token: "", account_id: "synthetic-account" }, last_refresh: new Date().toISOString() }))
NODE

"$runtime" network create --internal "$network" >/dev/null
bash "$root/container-run.sh" "$runtime" -d --name "$provider" --network "$network" --network-alias codex-oauth-provider \
  -v "$root/codex-oauth-shape-provider.mjs:/probe/provider.mjs:ro" --entrypoint node "$image" /probe/provider.mjs >/dev/null
provider_ip=$("$runtime" inspect --format "{{(index .NetworkSettings.Networks \"$network\").IPAddress}}" "$provider")
cat > "$tmp/codex-home/config.toml" <<TOML
model = "gpt-6.2-sol"
model_provider = "hacienda"
approval_policy = "never"
sandbox_mode = "read-only"
model_catalog_json = "/tmp/codex-home/models.json"
[features]
apps = false
[model_providers.hacienda]
name = "Synthetic Hacienda OAuth probe"
base_url = "http://$provider_ip:8182/v1"
wire_api = "responses"
requires_openai_auth = true
env_http_headers = { "X-Hacienda-Gateway-Token" = "HACIENDA_GATEWAY_TOKEN" }
TOML
ready=false
for _ in $(seq 1 100); do
  if "$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(()=>process.exit(0),()=>process.exit(1))' >/dev/null 2>&1; then ready=true; break; fi
  sleep .1
done
test "$ready" = true

set +e
cli_output=$(timeout --kill-after=5s 90s bash "$root/container-run.sh" "$runtime" --name "$client" --rm --network "$network" --read-only --cap-drop=all --security-opt=no-new-privileges \
  --pids-limit=128 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
  -e CODEX_HOME=/tmp/codex-home -e HOME=/tmp/home -e PROVIDER_IP="$provider_ip" -e HACIENDA_GATEWAY_TOKEN=synthetic-gateway-token \
  -v "$codex_dir:/opt/codex:ro" -v "$tmp/codex-home:/tmp/codex-home:rw" -v "$tmp/work:/work:rw" \
  --entrypoint sh "$image" -ec 'cd /work; node -e '\''fetch("http://"+process.env.PROVIDER_IP+":8182/audit").then(r=>console.log("local_provider_reachable="+r.ok),()=>console.log("local_provider_reachable=false"))'\''; node -e '\''fetch("https://example.com",{signal:AbortSignal.timeout(800)}).then(()=>console.log("public_egress=reachable"),()=>console.log("public_egress=blocked"))'\''; mkdir -p /tmp/modelgen/codex; HOME=/tmp/modelgen CODEX_HOME=/tmp/modelgen/codex node /opt/codex/bin/codex.js debug models > /tmp/codex-home/models.json; node /opt/codex/bin/codex.js login status; timeout 60s node /opt/codex/bin/codex.js exec --ephemeral --skip-git-repo-check --sandbox read-only --model gpt-6.2-sol --json "Reply OK." </dev/null' 2>&1)
cli_exit=$?
set -e

audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
printf 'synthetic_oauth_gateway_audit=%s\n' "$audit"
client_completed=$([[ "$cli_output" == *'"type":"turn.completed"'* ]] && printf 1 || printf 0)
network_isolated=$([[ "$cli_output" == *'local_provider_connectivity=ok'* && "$cli_output" == *'external_egress=blocked'* ]] && printf 1 || printf 0)
printf 'codex_exit=%s turn_completed=%s\n' "$cli_exit" "$client_completed"
if [[ $cli_exit -ne 0 || $client_completed -ne 1 || $network_isolated -ne 1 || "$cli_output" != *'Logged in using ChatGPT'* ]]; then
  printf '%s\n' "$cli_output" >&2
fi
node -e 'const x=JSON.parse(process.argv[1]);process.stdout.write(JSON.stringify({providerRequests:x.requests,authBearer:x.authBearer,accountId:x.accountId,gatewayToken:x.gatewayToken,catalogRequests:x.catalogRequests})+"\n")' "$audit"

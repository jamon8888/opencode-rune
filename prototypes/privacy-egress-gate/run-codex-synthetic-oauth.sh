#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runtime=${CONTAINER_RUNTIME:-podman}
image=${PROBE_IMAGE:-node:22-bookworm-slim}
codex_dir=$(readlink -f /srv/jamin/.npm-global/lib/node_modules/@openai/codex)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/codex-synthetic-oauth.XXXXXX")
suffix=$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')
network="codex-oauth-probe-$suffix"
provider="codex-oauth-provider-$suffix"
cleanup() {
  "$runtime" rm -f "$provider" >/dev/null 2>&1 || true
  "$runtime" network rm "$network" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT

mkdir -p "$tmp/codex-home" "$tmp/work"
git -C "$tmp/work" init -q
cat > "$tmp/codex-home/config.toml" <<'TOML'
model = "probe-model"
model_provider = "hacienda"
approval_policy = "never"
sandbox_mode = "read-only"
[features]
apps = false
[model_providers.hacienda]
name = "Synthetic Hacienda OAuth probe"
base_url = "http://codex-oauth-provider:8182/v1"
wire_api = "responses"
requires_openai_auth = true
model_catalog_url = "http://codex-oauth-provider:8182/catalog"
env_http_headers = { "X-Hacienda-Gateway-Token" = "HACIENDA_GATEWAY_TOKEN" }
TOML
node - "$tmp/codex-home/auth.json" <<'NODE'
const fs = require("node:fs")
const payload = Buffer.from(JSON.stringify({ exp: Math.floor(Date.now() / 1000) + 86400, "https://api.openai.com/auth": { chatgpt_account_id: "synthetic-account", chatgpt_user_id: "synthetic-user", chatgpt_plan_type: "plus" } })).toString("base64url")
const jwt = `eyJhbGciOiJub25lIn0.${payload}.synthetic-signature`
fs.writeFileSync(process.argv[2], JSON.stringify({ auth_mode: "chatgpt", tokens: { id_token: jwt, access_token: jwt, refresh_token: "", account_id: "synthetic-account" }, last_refresh: new Date().toISOString() }))
NODE

"$runtime" network create "$network" >/dev/null
"$runtime" run -d --name "$provider" --network "$network" --network-alias codex-oauth-provider \
  -v "$root/codex-oauth-shape-provider.mjs:/probe/provider.mjs:ro" --entrypoint node "$image" /probe/provider.mjs >/dev/null
ready=false
for _ in $(seq 1 100); do
  if "$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(()=>process.exit(0),()=>process.exit(1))' >/dev/null 2>&1; then ready=true; break; fi
  sleep .1
done
test "$ready" = true

set +e
cli_output=$("$runtime" run --rm --network "$network" --read-only --cap-drop=all --security-opt=no-new-privileges \
  --pids-limit=128 --tmpfs /tmp:rw,nosuid,nodev,size=128m \
  -e CODEX_HOME=/tmp/codex-home -e HOME=/tmp/home -e HACIENDA_GATEWAY_TOKEN=synthetic-gateway-token \
  -v "$codex_dir:/opt/codex:ro" -v "$tmp/codex-home:/tmp/codex-home:rw" -v "$tmp/work:/work:rw" \
  --entrypoint sh "$image" -ec 'cd /work; node /opt/codex/bin/codex.js login status; timeout 15s node /opt/codex/bin/codex.js exec --ephemeral --skip-git-repo-check --sandbox read-only --model probe-model --json "Reply OK." </dev/null' 2>&1)
cli_exit=$?
set -e

audit=$("$runtime" exec "$provider" node -e 'fetch("http://127.0.0.1:8182/audit").then(r=>r.json()).then(x=>process.stdout.write(JSON.stringify(x)))')
printf 'synthetic_oauth_gateway_audit=%s\n' "$audit"
node -e 'const x=JSON.parse(process.argv[1]);if(x.requests>0){if(x.authBearer!==x.requests||x.accountId!==x.requests||x.gatewayToken!==x.requests)process.exit(1);process.stdout.write("result=local_gateway_received_synthetic_oauth_and_local_token\n");process.exit(0)};if(Number(process.argv[2])!==124||Number(process.argv[3])!==1||x.catalogRequests!==0)process.exit(1);process.stdout.write("result=codex_recognized_synthetic_chatgpt_login_but_did_not_reach_custom_gateway\n")' "$audit" "$cli_exit" "$([[ "$cli_output" == *'Logged in using ChatGPT'* ]] && printf 1 || printf 0)"
printf 'codex_exit=%s model_catalog_error=%s\n' "$cli_exit" "$([[ "$cli_output" == *'failed to refresh available models'* ]] && printf yes || printf no)"

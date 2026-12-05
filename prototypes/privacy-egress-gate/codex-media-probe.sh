#!/usr/bin/env sh
set -eu
set +e
printf '%s\n' 'Describe the attached synthetic image.' | HACIENDA_GATEWAY_TOKEN=synthetic-gateway-token timeout 90s node /opt/codex/bin/codex.js exec --skip-git-repo-check --sandbox read-only --model gpt-6.2-sol --json --image /probe/synthetic.png - >/tmp/codex-media-probe.jsonl 2>/tmp/codex-media-probe.err
status=$?
set -e
printf 'codex_media_probe_exit=%s\n' "$status"
test "$status" -ne 0

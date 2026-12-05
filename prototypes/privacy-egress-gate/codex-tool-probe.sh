#!/usr/bin/env sh
set -eu
# The outer rootless Podman boundary supplies isolation; nested bwrap cannot create a user namespace here.
events=$(printf '%s\n' 'TOOL_RESULT_PROBE: summarize Jean Dupont (jean.dupont@example.test, +33 6 12 34 56 78).' | HACIENDA_GATEWAY_TOKEN=synthetic-gateway-token timeout 120s node /opt/codex/bin/codex.js exec --skip-git-repo-check --sandbox danger-full-access --model gpt-6.2-sol --json -)
printf '%s\n' "$events" | node -e 'let s="";process.stdin.on("data",x=>s+=x).on("end",()=>{const n=s.split("\n").filter(l=>{try{return JSON.parse(l).type==="turn.completed"}catch{return false}}).length;if(n!==1)process.exit(1);process.stdout.write("codex_tool_cycle=completed\n")})'

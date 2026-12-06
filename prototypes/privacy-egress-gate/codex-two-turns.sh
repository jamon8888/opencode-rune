#!/usr/bin/env sh
set -u
mkdir -p /tmp/modelgen/codex
HOME=/tmp/modelgen CODEX_HOME=/tmp/modelgen/codex node /opt/codex/bin/codex.js debug models > /tmp/codex-home/models.json
login_status=$(node /opt/codex/bin/codex.js login status 2>&1)
case "$login_status" in *"Logged in using ChatGPT"*) logged_in=1 ;; *) logged_in=0 ;; esac
set +e
first=$(timeout 240s node /opt/codex/bin/codex.js exec --skip-git-repo-check --sandbox read-only --model gpt-6.2-sol --json 'Summarize Jean Dupont (jean.dupont@example.test, +33 6 12 34 56 78).' </dev/null 2>&1)
first_status=$?
set -e
thread=$(printf '%s\n' "$first" | node -e 'let s="";process.stdin.on("data",x=>s+=x).on("end",()=>{for(const l of s.split("\n")){try{const e=JSON.parse(l);if(e.type==="thread.started")process.stdout.write(e.thread_id)}catch{}}})')
second_status=skipped
second=
if [ -n "$thread" ]; then
  set +e
  second=$(timeout 240s node /opt/codex/bin/codex.js exec resume --json "$thread" 'Continue using the same pseudonym for that person.' </dev/null 2>&1)
  second_status=$?
  set -e
fi
turns=$(printf '%s\n%s\n' "$first" "$second" | node -e 'let s="";process.stdin.on("data",x=>s+=x).on("end",()=>process.stdout.write(String(s.split("\n").filter(l=>{try{return JSON.parse(l).type==="turn.completed"}catch{return false}}).length)))')
printf 'codex_logged_in=%s first_exit=%s resumed_exit=%s completed_turns=%s\n' "$logged_in" "$first_status" "$second_status" "$turns"

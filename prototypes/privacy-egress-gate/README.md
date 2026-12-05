# Privacy egress gate spike

Throwaway, synthetic-only proof for Wayfinder #13. Run it with an installed OpenCode v2 CLI, Node.js, Bash, and Git:

```sh
bash prototypes/privacy-egress-gate/run.sh
```

The script starts a loopback fake provider/gate and runs two isolated CLI sessions:

1. With the local server hook loaded, the hook replaces `RAW_CANARY_PERSON` with `PERSON_TOKEN_1` and signs the exact request body. The gate accepts only valid signatures and refuses raw canaries.
2. With the hook removed, the CLI sends the raw canary to the configured local gate, which refuses it. The gate never forwards requests outside localhost.

The prototype checks one native HTTP session path on the installed CLI. It does not launch Rune, call Hacienda, enforce OS network isolation, use OAuth, inspect real personal data, or cover WebSocket/stateless generation. A follow-up against the documented `POST /api/experimental/generate/text` route on v2.4.2 also stopped at `ModelNotFoundError`: the config endpoint showed the synthetic provider config, while `/api/provider` returned no registered providers. No request reached the fake gate, so stateless egress remains unverified; this is a model/provider registration mismatch in the probe setup, not evidence that the route is protected or bypasses the hook.

Expected counters across both runs: the first has accepted requests and zero raw accepts; the second increases rejected and raw-rejected counts while raw-accepted stays zero. Temporary configuration, logs, session state, and generated server credentials are removed on exit.

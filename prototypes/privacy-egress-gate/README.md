# Privacy egress gate spike

Synthetic, manual demonstration tooling for Wayfinder #13. The scripts print observed process statuses and audit counters; they do not assert expected outcomes or serve as automated tests. Run only with synthetic values, never a client dossier. Use an installed OpenCode v2 CLI, Node.js, Bash, and Git:

```sh
bash prototypes/privacy-egress-gate/run.sh
```

For a Linux rootless container smoke, use Podman or Docker, a Node.js 22 image, and the installed OpenCode binary:

```sh
OPENCODE_BIN="$(command -v opencode)" bash prototypes/privacy-egress-gate/run-container.sh
```

The container variant uses `--network none`, a read-only root filesystem and matter mirror, dropped capabilities, and no host credential mounts. It reports external connectivity, visibility of the adjacent synthetic original, hook-enabled session status, and the loopback gate counters after the hook is removed. The container image and CLI binary must already be available locally.

The script starts a loopback fake provider/gate and runs two isolated CLI sessions:

1. With the local server hook loaded, the hook replaces `RAW_CANARY_PERSON` with `PERSON_TOKEN_1` and signs the exact request body. The gate accepts only valid signatures and refuses raw canaries.
2. With the hook removed, the CLI sends the raw canary to the configured local gate, which refuses it. The gate never forwards requests outside localhost.

The prototype checks one native HTTP session path on the installed CLI. The container variant demonstrates Linux network-namespace and mount primitives, not Rune integration or a production supervisor. Its synthetic HMAC key is shared with the CLI/plugin process, so the signature is not a trust boundary against a compromised process or plugin. It does not call Hacienda, use OAuth, inspect real personal data, or cover WebSocket/stateless generation. A follow-up against the documented `POST /api/experimental/generate/text` route on v2.4.2 also stopped at `ModelNotFoundError`: the config endpoint showed the synthetic provider config, while `/api/provider` returned no registered providers. No request reached the fake gate, so stateless egress remains unverified; this is a model/provider registration mismatch in the probe setup, not evidence that the route is protected or bypasses the hook.

The output includes the gate counters from both runs so a reviewer can inspect accepted and refused requests. Temporary configuration, logs, session state, and generated server credentials are removed on exit.

## Split-network relay probe

To test an independent network boundary and a relay that owns transformation, run:

```sh
OPENCODE_BIN="$(command -v opencode)" bash prototypes/privacy-egress-gate/run-network-split.sh
```

The CLI runs on a Podman internal network shared only with the relay. A separate internal network connects the relay to the fake provider. The CLI probe cannot reach the provider's address or the public network; OpenCode sends two requests to the relay; the relay replaces the synthetic canary; the provider records two pseudonymized requests and zero raw canaries. The script removes its containers, networks, and temporary files.

This demonstrates a Linux network topology where provider traffic can traverse a separate relay without a shared HMAC key. It is still only a synthetic marker replacement in the relay, not Hacienda redaction or coverage of all provider/request paths. The provider is another local container, so this does not prove live external egress through the relay. Rune launch, OAuth, CLI tools/MCP, files, WebSocket/stateless generation, host IPC, other OSes, and real PII remain unverified. Do not use matter data.

## Hacienda relay with Codex and Claude Code

For a Linux synthetic-only protocol observation, provide the Hacienda candidate binary and cached GLiNER2 model:

```sh
HACIENDA_BIN=/path/to/hacienda \
HACIENDA_MODEL_DIR=/path/to/gliner2-pii \
bash prototypes/privacy-egress-gate/run-cli-hacienda-split.sh
```

The runner uses isolated Podman internal networks, an Ubuntu 24.04 container for the Hacienda binary, and Node 22 containers for Codex CLI 0.173.0 and Claude Code 2.1.330. Each CLI gets an empty temporary home/config and synthetic credentials. Codex uses a fabricated ChatGPT OAuth login and a relay on its only network route; Claude Code uses a fabricated Anthropic API token and the same relay. This observes the relay path, not Hacienda's native Claude Messages gateway (which rejects the current CLI DTO). Set `CODEX_ONLY=1` or `CLAUDE_ONLY=1` to isolate one client. Each invocation starts at most one Codex process; `continuationAliasObserved` records that the first alias appeared in the explicit synthetic follow-up payload, and is not a multi-session or concurrent-client continuity audit. The fake provider records synthetic raw PII canaries and returns protocol-shaped SSE streams. The runner prints observations for unsupported metadata, Hacienda-offline behavior, Codex image refusal, Codex and Claude Bash tool/result cycles, and a separate tool-result protocol payload. Hacienda binds to loopback inside the relay's network namespace; the CLI can reach only the relay listener, while Hacienda and its loopback-only synthetic provider remain unreachable on the CLI network.

Historical result (VPS, 2026-12-05): Codex completed two resumed Responses turns and a tool cycle; Claude Code 2.1.330 completed a Messages turn and a Bash tool cycle. That run used an earlier relay and network arrangement, so it does not verify the current loopback-only Hacienda topology.

Current replay (VPS, 2026-12-06): all four CLI direct-service probes and public egress were blocked. The Codex CLI sent six synthetic Responses requests; four failed closed during per-string Hacienda redaction, after 949 Hacienda calls total, and Codex completed no turns. The provider audit showed only two separate manual relay probes, four pseudonym tokens, and zero raw canaries. The Hacienda pseudonym roundtrip returned HTTP 200 twice and kept a stable alias; relay reveal returned 403 and local reveal succeeded, but `exactCasePreserved=false`. The unsupported-metadata and tool-result manual probes returned 200; the Hacienda-offline probe returned 502. The current path is therefore only partial synthetic evidence: Codex request redaction latency and detector completeness remain unresolved. This does not verify Claude Code, tool cycles, full PII coverage, a Rune-managed launch, or production data handling.

The synthetic Codex OAuth file replaces any auth file inside the temporary container home; no host credentials are mounted. Codex's OAuth bearer is transiently received by the relay, so this does not satisfy a policy forbidding any intermediary receipt. The fabricated Claude API token is likewise used only for this local synthetic path. Hacienda’s reveal route accepts a token without matter/document scope; exact restoration needs a local source-span map, and `pii:reveal` must not be granted to the general relay. The `exec --image` request is refused before Hacienda/provider egress; it is not OCRed, so media must remain unavailable until a validated OCR/media contract exists. One actual Codex shell tool/result cycle and a separate tool-output fixture are covered; other Codex tools, MCP, auxiliary APIs and hostile tool output are not. The native Claude/Hacienda gateway remains incompatible for the tested request shape; the passing result is Claude Code to the relay, not to Hacienda's strict native gateway. No real OAuth credential, real provider, Rune supervisor, actual client data, or non-Linux platform is exercised. Long individual messages can still exceed GLiNER2's token limit; see Hacienda issue #203. Never point this probe at client data or a live provider.

## Codex synthetic ChatGPT OAuth shape probe

Run `bash prototypes/privacy-egress-gate/run-codex-synthetic-oauth.sh` to exercise Codex's custom-provider auth route without reading a user's credentials. The runner creates a fabricated JWT/account ID, disables hosted Apps/MCP, configures `requires_openai_auth = true` and a separate `X-Hacienda-Gateway-Token`, and uses Codex's local `model_catalog_json` to avoid the remote catalog dependency. A rootless Podman internal network permits only the fake local Responses provider; the runner reports provider reachability and public-egress observations. The provider records only whether Authorization, ChatGPT-Account-ID and the gateway token are present; it never stores values or request bodies. The prompt is `Reply OK.` and no host credentials are mounted.

Current VPS observation with Codex CLI 0.173.0: Codex recognized the fabricated ChatGPT login, completed one Responses turn, and the fake provider received one request with Authorization, ChatGPT-Account-ID, and gateway-token headers present. The audit was `requests=1`, `authBearer=1`, `accountId=1`, `gatewayToken=1`; the local model catalog caused no provider catalog request. The runner prints CLI status and counters for manual review. This observes synthetic credential forwarding to a custom endpoint; it does not verify a valid OAuth credential, account entitlement, provider acceptance, supplier authorization, or Rune integration. A diagnostic trace also observed connection attempts to the `chatgpt.com` origin; those attempts were blocked in the internal network, and their exact paths/payloads were not established. Treat them as uncovered auxiliary calls until separately enumerated and mediated. No real account or matter data was used.

---

## PS-3 synthetic Linux supervisor probe (dev line)

This is a manual, synthetic-only Podman launcher. It does not integrate with Rune or establish protected mode. It mounts a fabricated document mirror read-only, gives the CLI a fresh temporary HOME/XDG tree, drops the host environment, and gives the CLI an internal network whose only route is the Hacienda-backed relay. A temporary identity file checks launch plumbing only; it is not an authenticated supervisor identity.

Requirements: rootless Podman, the `opencode` CLI, a local Hacienda executable with the protected PII routes, and a local GLiNER2 checkpoint. The fixture uses fabricated values only. Supply Hacienda paths explicitly:

```sh
HACIENDA_BIN=/path/to/hacienda \
HACIENDA_MODEL_DIR=/path/to/gliner2-pii \
OPENCODE_BIN="$(command -v opencode)" \
bash prototypes/privacy-egress-gate/run-ps3-linux-supervisor.sh
```

The runner refuses to launch the CLI unless Hacienda responds to its authenticated configuration endpoint and the relay audit endpoint is reachable. Inside the CLI container, the synthetic identity file must match the session marker; the mirror must be readable and not writable; the original, synthetic credential, and host socket must be absent; direct provider, Hacienda, and public-IP requests must fail. A private OpenCode server listens on container loopback, and `opencode run --server` reaches it through a content-free trace proxy. The CLI has an explicit config with a synthetic OpenAI-compatible provider, a 90-second timeout, and a 5-second kill grace period. On CLI success, the script checks Hacienda-offline fail-closed behavior, unchanged provider count, absence of raw canaries at the fake provider, and presence of pseudonym tokens. EXIT/INT/TERM/HUP cleanup removes the temporary tree and all Podman containers and networks.

The client container also verifies it did not inherit the runner's `HOST_ENV_CANARY` sentinel variable, and prints a `supervisor-state:` trace (`idle` → `launching` → `awaiting-hook-proof` → `protected`) using the state names of the feature crate's supervisor machine (`features/matter-supervisor` in the `ps3-supervisor-spike` line). The trace is a naming-parity aid only: this harness is not Rune, its `protected` line is synthetic, and no hook proof is verified.

### VPS evidence (6 Dec 2026)

- Hacienda `0.1.0` built at `/srv/jamin/orca/workspaces/hacienda-engine/fix-calamine-advisory/target/release/hacienda`; the pinned checkpoint exists at `/srv/jamin/.cache/hacienda-secrecy-client/gliner2-pii/model.safetensors`.
- Rootless Podman 4.9.3 is available. Its default systemd cgroup manager fails with an sd-bus interactive-auth error; `/tmp/ps3-podman-cgroupfs` selects the cgroupfs manager and preserves `--pids-limit=96`. Docker socket access is unavailable.
- Exact command used:

  ```sh
  HACIENDA_BIN=/srv/jamin/orca/workspaces/hacienda-engine/fix-calamine-advisory/target/release/hacienda \
  HACIENDA_MODEL_DIR=/srv/jamin/.cache/hacienda-secrecy-client/gliner2-pii \
  CONTAINER_RUNTIME=/tmp/ps3-podman-cgroupfs \
  OPENCODE_BIN="$(command -v opencode)" \
  bash prototypes/privacy-egress-gate/run-ps3-linux-supervisor.sh
  ```

- Rootless `--internal` networks on this Podman version have DNS disabled. The relay alias therefore did not resolve; the client container now maps `relay` to the inspected relay IP with `--add-host`. Provider and Hacienda destinations are passed by inspected IP.
- Isolation checks passed: mirror read-only; source, synthetic credential, and host socket absent; direct provider, direct Hacienda, and internet requests denied.
- OpenCode CLI `v2.4.2` handshake trace (only methods, paths, statuses, and SSE event types are emitted): `GET /api/info` 200, `GET /api/location` 200, `POST /api/session` 200, `GET /api/event` with `server.connected`, model selection 204, then `POST /api/session/<synthetic-id>/prompt` 200. The run received `session.execution.succeeded`; it was not stuck before prompt submission. The earlier event-only observation omitted the CLI's HTTP request sequence because its private stdio server did not expose those requests in the logs we captured.
- The completed turn sent 2 relay requests through Hacienda (4 redaction calls); the synthetic provider saw 2 requests, 0 raw canaries, and 8 pseudonym tokens. After Hacienda was stopped, the relay returned 502 and the provider request count stayed 2. Cleanup completed and no probe containers or networks remained.
- `OPENCODE_DISABLE_MODELS_FETCH=true` is set, but a separate VPS check observed that this CLI may still attempt the models.dev catalog URL. The network boundary denies public egress, so the probe does not rely on that flag as an egress control.

This is partial evidence for Linux container primitives and one synthetic text turn only. It does not prove authenticated supervisor identity, server switching, crash recovery, UI integration, non-Linux support, or full route/tool coverage. It is not production or protected-mode code. Do not use real credentials, documents, or provider accounts.

# Privacy egress gate spike

Throwaway, synthetic-only proof for Wayfinder #13. Run it with an installed OpenCode v2 CLI, Node.js, Bash, and Git:

```sh
bash prototypes/privacy-egress-gate/run.sh
```

For a Linux rootless container smoke, use Podman or Docker, a Node.js 22 image, and the installed OpenCode binary:

```sh
OPENCODE_BIN="$(command -v opencode)" bash prototypes/privacy-egress-gate/run-container.sh
```

The container variant uses `--network none`, a read-only root filesystem and matter mirror, dropped capabilities, and no host credential mounts. It verifies an external connection fails, the adjacent synthetic original is absent, the hook-enabled session has two accepted transformed requests, and removing the hook makes two raw-canary requests fail closed at the loopback gate. The container image and CLI binary must already be available locally.

The script starts a loopback fake provider/gate and runs two isolated CLI sessions:

1. With the local server hook loaded, the hook replaces `RAW_CANARY_PERSON` with `PERSON_TOKEN_1` and signs the exact request body. The gate accepts only valid signatures and refuses raw canaries.
2. With the hook removed, the CLI sends the raw canary to the configured local gate, which refuses it. The gate never forwards requests outside localhost.

The prototype checks one native HTTP session path on the installed CLI. The container variant demonstrates Linux network-namespace and mount primitives, not Rune integration or a production supervisor. Its synthetic HMAC key is shared with the CLI/plugin process, so the signature is not a trust boundary against a compromised process or plugin. It does not call Hacienda, use OAuth, inspect real personal data, or cover WebSocket/stateless generation. A follow-up against the documented `POST /api/experimental/generate/text` route on v2.4.2 also stopped at `ModelNotFoundError`: the config endpoint showed the synthetic provider config, while `/api/provider` returned no registered providers. No request reached the fake gate, so stateless egress remains unverified; this is a model/provider registration mismatch in the probe setup, not evidence that the route is protected or bypasses the hook.

Expected counters across both runs: the first has accepted requests and zero raw accepts; the second increases rejected and raw-rejected counts while raw-accepted stays zero. Temporary configuration, logs, session state, and generated server credentials are removed on exit.

## Split-network relay probe

To test an independent network boundary and a relay that owns transformation, run:

```sh
OPENCODE_BIN="$(command -v opencode)" bash prototypes/privacy-egress-gate/run-network-split.sh
```

The CLI runs on a Podman internal network shared only with the relay. A separate internal network connects the relay to the fake provider. The CLI probe cannot reach the provider's address or the public network; OpenCode sends two requests to the relay; the relay replaces the synthetic canary; the provider records two pseudonymized requests and zero raw canaries. The script removes its containers, networks, and temporary files.

This demonstrates a Linux network topology where provider traffic can traverse a separate relay without a shared HMAC key. It is still only a synthetic marker replacement in the relay, not Hacienda redaction or coverage of all provider/request paths. The provider is another local container, so this does not prove live external egress through the relay. Rune launch, OAuth, CLI tools/MCP, files, WebSocket/stateless generation, host IPC, other OSes, and real PII remain unverified. Do not use matter data.

## Hacienda relay with Codex and Claude Code

For a Linux synthetic-only protocol smoke, provide the Hacienda candidate binary and cached GLiNER2 model:

```sh
HACIENDA_BIN=/path/to/hacienda \
HACIENDA_MODEL_DIR=/path/to/gliner2-pii \
bash prototypes/privacy-egress-gate/run-cli-hacienda-split.sh
```

The runner uses isolated Podman internal networks, an Ubuntu 24.04 container for the Hacienda binary, and Node 22 containers for Codex CLI 0.173.0 and Claude Code 2.1.330. Each CLI gets an empty temporary home/config and synthetic credentials. Codex uses a fabricated ChatGPT OAuth login and a relay on its only network route; Claude Code uses Hacienda's native Messages gateway through a loopback-only sidecar. Set `CODEX_ONLY=1` to run and assert only the Codex path while the known Claude native gateway incompatibility is being fixed. The fake provider rejects and counts synthetic raw PII canaries and returns protocol-shaped SSE streams. The runner also checks unsupported metadata, Hacienda-offline behavior, and that Codex image input fails closed before Hacienda/provider egress because this relay has no OCR/media contract.

Current Codex OAuth + PII result (VPS, 2026-12-05): `CODEX_ONLY=1` completes two resumed OAuth-shaped Codex Responses turns through the real local Hacienda binary and GLiNER2 checkpoint. Hacienda made 18 redaction calls across two resumed Codex turns; the fake provider received two transformed requests with 34 pseudonym tokens and zero raw canaries. The fake provider echoed one alias from turn one, and its audit confirmed that alias appeared in turn two (`contextAliasPreserved=1`); the response is a protocol fixture, not an LLM answer. The relay observed presence of Codex Bearer, ChatGPT-Account-ID, and the separate gateway token, but did not record their values. The fake provider saw only the relay’s synthetic service Bearer; it saw no account ID or gateway token. Hacienda receives the prompt text for redaction with the relay service credential, never the Codex OAuth headers. The unsupported metadata canary and Hacienda-offline probes each returned 502 without provider egress. Codex resumed the same synthetic session by thread ID; this does not test fresh-session restoration. The temporary CODEX_HOME/session transcript is deleted on runner exit. Production must isolate, protect, and purge matter transcripts. A separate local API probe redacted the same synthetic name twice and confirmed the alias is stable. Hacienda denied reveal to the relay’s `documents:process` token (403); a distinct `pii:reveal` token revealed a normalized value, but original casing was not preserved (`exact_case_preserved=0`). Reproduce with `CODEX_ONLY=1 HACIENDA_BIN=<candidate-binary> HACIENDA_MODEL_DIR=<local-gliner-checkpoint> bash prototypes/privacy-egress-gate/run-cli-hacienda-split.sh`. The full runner exits non-zero because Claude Code's native gateway request is rejected with HTTP 400 before it reaches the fake provider. A schema-only audit (no prompt values) shows top-level keys `context_management`, `output_config`, and message-level `output_config`, plus text-block `cache_control`; the current Hacienda candidate's strict Messages DTO does not accept this shape. The diagnostic proxy records method/path and field names/types only. Do not weaken the gateway validator or claim Claude compatibility until Hacienda publishes and validates a compatible request contract. Both unsupported-metadata and Hacienda-offline probes remain fail-closed (HTTP 502, no extra provider request) when run past the native Claude step.

The synthetic OAuth file is fabricated and replaces any client auth file inside the temporary container home; no real account credentials are mounted. The Codex OAuth headers are transiently received by the relay process, so this does not satisfy a policy forbidding relay receipt of those credentials. Hacienda’s reveal route accepts a token without matter/document scope; exact display restoration needs a local source-span map, and `pii:reveal` must not be granted to the general relay. This proves two short text turns in one synthetic Codex session through the local Hacienda redaction relay and fake provider, plus that Codex image input is refused before provider egress. A separate Responses protocol fixture places synthetic PII in a `function_call_output.output` field; the relay sends it through Hacienda and the fake provider receives only pseudonyms. That fixture tests relay handling, not an actual Codex tool invocation/result cycle. Image input is not OCRed or inspected; refusal is the only supported safe behavior in this relay. The full runner still reproduces the Claude Code/Hacienda native Messages incompatibility for the exact tested versions; it does not establish that all Claude configurations fail. No real OAuth credential, real provider, Rune UI/supervisor, actual CLI tool/MCP call, auxiliary APIs, actual client data, or non-Linux platform is exercised. Long individual messages can still exceed GLiNER2's token limit; see Hacienda issue #203. Never point this probe at client data or a live provider.

## Codex synthetic ChatGPT OAuth shape probe

Run `bash prototypes/privacy-egress-gate/run-codex-synthetic-oauth.sh` to exercise Codex's custom-provider auth route without reading a user's credentials. The runner creates a fabricated JWT/account ID, disables hosted Apps/MCP, configures `requires_openai_auth = true` and a separate `X-Hacienda-Gateway-Token`, and uses Codex's local `model_catalog_json` to avoid the remote catalog dependency. A rootless Podman internal network permits only the fake local Responses provider; the runner checks that the provider is reachable and public egress is blocked. The provider records only whether Authorization, ChatGPT-Account-ID and the gateway token are present; it never stores values or request bodies. The prompt is `Reply OK.` and no host credentials are mounted.

Current VPS result with Codex CLI 0.173.0: Codex recognized the fabricated ChatGPT login, completed one Responses turn, and the fake provider received exactly one request with all three expected headers. The audit was `requests=1`, `authBearer=1`, `accountId=1`, `gatewayToken=1`; the local model catalog caused no provider catalog request. The runner exits non-zero unless the CLI emits `turn.completed`, all counters match, and its isolated network blocks external egress. This verifies synthetic credential forwarding mechanics to a custom endpoint; it does not verify a valid OAuth credential, account entitlement, provider acceptance, supplier authorization, or Rune integration. A diagnostic trace also observed connection attempts to the `chatgpt.com` origin; those attempts were blocked in the internal network, and their exact paths/payloads were not established. Treat them as uncovered auxiliary calls until separately enumerated and mediated. No real account or matter data was used.

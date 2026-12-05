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

The runner uses isolated Podman internal networks, an Ubuntu 24.04 container for the Hacienda binary, and Node 22 containers for Codex CLI 0.173.0 and Claude Code 2.1.330. Each CLI gets an empty temporary home/config and a synthetic key. The relay is its only network route; Hacienda and the fake provider are on a separate internal network. The fake provider rejects and counts the synthetic raw PII canaries and returns protocol-shaped SSE streams through the relay. The runner then checks two failure paths: a canary in an unsupported metadata field and Hacienda going offline. Both must return HTTP 502, with no additional provider request. Expected audit: four relay requests, two transformed and two refused; zero redaction/provider errors on successful requests; two redaction errors on refused requests; two provider requests with zero raw canaries and pseudonym tokens. All containers, networks, temporary credentials and files are removed on exit.

This proves only that these CLI versions can send one short synthetic text request through a local Hacienda redaction relay to local fake providers. No OAuth, real provider, Rune UI/supervisor, tool/MCP calls, file/image inputs, auxiliary APIs, actual client data, or non-Linux platform is exercised. Long individual messages can still exceed GLiNER2's token limit; see Hacienda issue #203. Never point this probe at client data or a live provider.

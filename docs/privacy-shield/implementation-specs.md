# Privacy Shield: implementation specs

These specs turn Wayfinder #2 and research issues #11–#14 into bounded engineering work. They are draft issue bodies, not authorization to handle real client files or claim a protected mode.

## Release gates

Release gates control enabling protected mode and real-matter use; they do not prevent opening or tracking bounded engineering tickets. Record unmet engineering prerequisites as issue dependencies and keep affected tickets blocked until those dependencies pass. Synthetic-only development may proceed where the ticket allows it. A pseudonymized passage can still disclose privileged facts or identify a person. No detector, sandbox, or provider route proves zero risk.

| Gate | Evidence required | Current result |
| --- | --- | --- |
| M0 — supplier and firm approval | Written firm approval of each supplier, account type, payload class, retention, region, subprocessors, and deletion terms; provider-specific auth route documented | Not met. #11 research is closed, but firm approval is external and must be recorded before real matter data is sent. |
| M1 — Hacienda and local RAG | Reviewed/merged protected DTO fix; legacy versions audited; local durable encrypted per-matter index, deletion and restore behavior demonstrated | Partial. The local Hacienda DTO candidate passes focused tests and its API OCR feature compiles in a CMake container, but it is unpublished and the candidate CLI manifest exposes no OCR feature. Durable RAG, legacy content disposition, and production key/storage lifecycle are not verified. |
| M2 — process confinement | Rune-managed launch on each supported OS; original and neighbor files inaccessible; tools/MCP and network policy enforced; failure blocks launch | Not met. A rootless Podman smoke with OpenCode CLI verifies network-none egress blocking, a read-only mirror, absent original, and a local gate rejecting raw prompts after hook removal. Synthetic Codex and Claude CLI probes establish that the clients can target local intermediaries, but do not prove Rune-managed launch, tool/MCP isolation, or protected-mode locking. Rune can select an external supervisor through `OPENCODE_SERVER_URL` without a core patch, but Settings › Servers can change the active server key and no protected lock or OS-integrated launch is proved. Full host IPC/sockets and other OS remain unverified. |
| M3 — provider egress | Provider-specific, end-to-end Rune capture for every enabled transport and auxiliary call; no direct fallback; unsupported routes refused | Not met. Rune is not integrated and direct custom endpoints still receive the raw canary. Synthetic Codex CLI 0.173.0 succeeds through a generic Hacienda redaction relay (one request, no raw canaries at the fake provider). Claude Code 2.1.330 also passed an earlier generic relay smoke, but its native Hacienda Messages gateway now returns HTTP 400 before provider egress: schema-only capture shows `context_management`, `output_config`, `messages[].output_config`, and text-block `cache_control`, which the candidate DTO rejects. Neither probe covers Rune sessions, auxiliary calls, tools/files, or bypass surfaces. See PS-4 #16 and PS-5 #20 for current evidence. |
| M4 — independent review and synthetic pilot | Independent reviewer reproduces supported-path and bypass checks from a clean install; threat model, incident response, revocation, purge, backup/restore, and rollback are exercised; UI/docs state limitations accurately; firm and supplier approval are recorded before any real-matter pilot | Not met. M0–M3 are unmet, and no independent review or end-to-end pilot has occurred. |

M0 is a human/legal gate; software work cannot satisfy it. M0 approval is required before using an actual provider account or real matter data. All M0–M4 gates must pass before a protected pilot handles real matter data; until then, use synthetic data only and ship no feature labeled protected.

## Draft tickets

Open bounded tickets once their scope and dependencies are reviewed, even when a prerequisite is unmet; use issue dependencies to make blocked work explicit. Keep provider and platform tickets separate so a partial result cannot be mistaken for universal coverage.

### PS-1 — Review and publish Hacienda protected document contract

**Part of:** Wayfinder #2, gate M1
**Depends on:** issue #14 decision and Hacienda maintainer review

**Scope:** review the isolated Hacienda candidate on `fix/wayfinder-14-safe-document-dtos`, then merge it in the Hacienda repository through its normal PR process. This ticket covers the document API contract and migration only; it does not claim the full RAG is production-ready.

**Acceptance criteria**

- Sync, async job storage/result, version DTOs, and nested structured extraction responses contain no original entity spans or extracted text outside the explicit pseudonymized content field.
- Protected routes refuse before extraction when pseudonymization, loaded NER, or required OCR capability is unavailable; PDFs/images fail closed unless both Tesseract build support and enabled runtime configuration are present.
- Long text is fully covered by NER: the pinned Candle GLiNER2 path must not silently discard suffix tokens at `max_position_embeddings`; see Hacienda [#203](https://github.com/jamon8888/hacienda-engine/issues/203).
- OCR preflight sniffs submitted bytes; a client-declared MIME cannot route PDF/image bytes through a non-OCR extractor. A generic octet-stream declaration is accepted only when content detection identifies a supported format and the matching capability is active.
- Tests exercise response serialization with synthetic canaries, including nested OCR page hierarchy; existing API unit and integration suites pass.
- Migration `0012` is applied to disposable legacy fixtures. A documented audit/purge procedure exists for legacy `document_versions.content`, which the migration cannot classify as raw versus pseudonymized.
- OCR languages shipped by supported packages are listed and verified; unsupported/missing language data fails closed with a content-free error.
- The changelog and OpenAPI describe protected versus generic extraction routes without implying anonymity.

**Out of scope:** encrypted durable RAG, firm approval, Rune wiring, provider access, and real client data.

### PS-2 — Build local per-matter RAG storage and lifecycle

**Part of:** Wayfinder #2, gate M1
**Depends on:** PS-1 merged; align with Hacienda Wayfinder [#145](https://github.com/jamon8888/hacienda-engine/issues/145) and [#154](https://github.com/jamon8888/hacienda-engine/issues/154); storage threat model and key ownership decision

**Acceptance criteria**

- Each matter has a distinct local namespace and cryptographic key boundary for source references, pseudonym mappings, chunks, embeddings, metadata, caches, and audit records.
- Ingestion uses only the protected Hacienda contract; no raw extraction DTO, original filename/path, or unredacted span enters the index, logs, telemetry, or crash reports.
- Embeddings and reranking run locally. Network capture shows no query, document text, or embedding sent to an external embedding/reranking service.
- Exact search and semantic search return pseudonymized passages with stable local document/page/chunk references. A query for a synthetic identity is resolved locally to its matter-scoped pseudonym before retrieval.
- Deleting a matter removes originals, mappings, index rows/files, vectors, caches, and derived artifacts; backup restore and key loss behavior are documented and manually verified.
- Cross-matter retrieval attempts return no result. Runtime checks use separate synthetic matters and canary identities.

**Out of scope:** returning original names to a model, cloud vector stores, and claims that pseudonymized facts are non-confidential.

**Feasibility checked against Hacienda Engine (2026-12-05):**

- `crates/hacienda-rag/src/backends/lancedb.rs` already provides durable embedded LanceDB, hybrid retrieval, and document deletion. Its chunk schema stores content, dense/sparse/multi-vector embeddings, metadata, dossier IDs, and version references. No encryption boundary is implemented in this RAG adapter; deleting rows alone is not secure erasure evidence.
- `apps/hacienda-secrecy-client/src-tauri/src/local_vault.rs` and `vault_integration.rs` encrypt original blobs and keep the SQLite catalogue separate from ciphertext. This does not encrypt or wrap the LanceDB index, and its current key resolver is a vault-level key rather than a per-matter RAG key boundary.
- Hacienda already tracks this storage lifecycle in Wayfinder #145 (SQLite canonical vault and derived LanceDB index) and #154 (key recovery/rotation). The checked-out `sqlite_vault.rs` explicitly records index intent only; it does not write or encrypt the RAG index. Reuse that owner-approved contract when it is delivered; do not create a competing Rune vault or treat the current foundation as complete.
- Therefore, PS-2 cannot be satisfied by selecting the existing LanceDB backend or reusing the secrecy-client vault as-is. First align the threat model and key lifecycle with Hacienda #145/#154, then implement or integrate authenticated encryption for every persisted RAG artifact and verify deletion/backup/restore behavior. Keep exact and semantic retrieval local; do not point embeddings or reranking at a hosted service.
- The reviewed repository paths are evidence for design only. This is not a claim that the current Hacienda RAG is safe for privileged matter data.

### PS-3 — Add Rune matter supervisor and fail-closed lifecycle

**Part of:** Wayfinder #2, gates M1–M2
**Depends on:** PS-1 and PS-2; platform-specific confinement design

**Acceptance criteria**

- Rune creates a fresh session bound to one matter and launches the CLI only against that matter's generated pseudonymized mirror.
- The supervisor identity is authenticated at session start and rechecked on server changes; changing to another active `ServerKey` clears protected state before any submission. `OPENCODE_SERVER_URL` alone is routing, not proof of the protected endpoint.
- The CLI process cannot read original files, sibling matter data, host credentials, or undeclared sockets; it cannot write to the mirror or original store.
- Missing Hacienda readiness, stale/invalid projection, failed sandbox setup, unsupported document type, or supervisor disconnect prevents provider submission and reports a content-free error.
- Provider egress stays blocked until the privacy hook is verified active; a missing, delayed, failed, disabled, or replaced hook, and every uncovered request path, blocks transmission before data reaches the provider.
- A raw session cannot be promoted into protected mode. Protected state is explicit, per-session, and shown only while every required check is live.
- Clean up temporary mirror/session data on normal close, cancellation, crash recovery, and expiry; persistent matter data follows the retention policy from PS-2.
- Manual runtime evidence covers each OS advertised as supported. Platforms without equivalent confinement are disabled for this mode.

**Rune seam audit (2026-12-05):** the Claude Connect screen exposes `claude auth login` and then refreshes the account/model catalog; this is credential setup, not a managed CLI launch or egress boundary. `apps/desktop/src/workspace/servers/sidecar/process.rs::spawn_detached` launches the OpenCode service with a cleared environment, but it is detached and does not confine filesystem or network access. `crates/opencode-plugin-runtime/src/process::Spec` and `start` provide child-process I/O, timeout, and lifecycle handling; they expose no filesystem/network policy. Do not treat these helpers or the Connect screen as a sandbox. PS-3 needs a new, explicitly enforced launch boundary. Under the no-core-change constraint, evaluate a separate supervisor as the only entry point to protected sessions; ordinary Rune sessions must remain visibly unprotected. If that cannot enforce filesystem, network, and UI/session state without core changes, the protected mode is infeasible under this constraint.

**Managed-server feasibility audit (2026-12-05):** Rune's `ensure_service` resolves either its bundled CLI or a system-installed CLI and starts `serve --service`; the service environment starts from inherited process variables and shell values. The existing dev-only isolated-server flag separates its registration/state location and port, but does not sandbox the process. This is a possible fork-level seam for a dedicated protected server profile, not a guarantee that users cannot connect to an ordinary server. Current [OpenCode server plugin documentation](https://github.com/anomalyco/opencode/blob/dev/services/site/src/docs/content/build/plugins/server.mdx) describes `http.request` for native session requests including `primary`, `compaction`, `title`, and `generate`; `experimental.ws.send` can rewrite outbound WebSocket frames but is explicitly experimental. These hooks are not a hard egress boundary: upstream [plugin-loading rules](https://github.com/anomalyco/opencode/blob/dev/AGENTS.md#plugin-loading) say server handlers do not wait for plugins, and an action may run with no hook if the plugin is not loaded yet. Upstream issue [#62096](https://github.com/anomalyco/opencode/issues/62096) reports that stateless `experimental.generate.text` bypasses session request hooks. Rune's desktop plugin API is separate and its composer APIs do not intercept every provider send. Therefore a server plugin alone is insufficient for protected mode. A candidate must add an independent fail-closed control that prevents provider egress until the required hook is verified active and blocks every uncovered route; it must also cover every enabled transport/provider path and prevent silent fallback to ordinary local or remote servers. Treat CLI subprocesses and non-native transports as uncovered until separately verified.

**Rune launch-selection audit (2026-12-05):** `apps/desktop/src/workspace/servers/sidecar/cli.rs::resolve_uncached` honors `OPENCODE_DESKTOP_CLI_DEV` only in non-packaged builds, then prefers the bundled CLI before PATH/system executables. `sidecar/mod.rs::ensure_service` directly appends `serve --service` and starts the resolved command; there is no plugin/feature hook in this selection path. Therefore a PATH wrapper cannot replace the CLI in the normal packaged build. The debug-only isolated-server flag changes registration/state and binds `0.0.0.0:3084`; it is not a containment boundary. An explicit connection path does exist: `opencode-kit::client::default_server` reads `OPENCODE_SERVER_URL`, and `sidecar::managed` returns false when it is set, so Rune skips local sidecar autostart and targets that URL. However, the settings server switcher can change the active `ServerKey`; the environment variable selects a server but does not lock the app to it. A standalone supervisor is therefore connectable without changing the core, but this path alone does not enforce protected state. The launch, server identity check, and server-switch behavior still need an enforced boundary (see `apps/desktop/src/workspace/servers/sidecar/mod.rs`, `crates/opencode-kit/src/client.rs`, `features/settings/src/pages/servers/switcher.rs`).

**Local egress-gate spike (2026-12-05; installed OpenCode CLI v2.4.2, Linux; not Rune):** an isolated `opencode run --standalone` used a fake OpenAI-compatible endpoint as its configured base URL. With a local server hook that replaced synthetic `RAW_CANARY_PERSON` text and HMAC-signed the exact transformed body, the fake relay accepted two requests and observed no raw canary. With the plugin removed, the same session produced two raw-canary requests; the relay rejected both (`accepted=2`, `rejected=2`, `rawAccepted=0`, `rawRejected=2` across both runs). This supports a candidate architecture for native session HTTP: statically route providers to an attestation-checking local relay and independently deny direct process egress. It does not prove the direct-egress deny, Rune's managed launch/UI, Hacienda redaction, OAuth, other providers/transports, or any non-Linux platform. A follow-up used the documented `POST /api/experimental/generate/text` path and expected `{providerID, id}` model reference; v2.4.2 still returned `ModelNotFoundError` before provider egress. In that isolated server, `/api/config` showed the synthetic provider configuration while `/api/provider` returned an empty list, and the plugin setup marker did not appear. This is an unresolved provider/plugin loading mismatch, not evidence of protection or bypass. The stateless route remains unverified, consistent with upstream issue [#62096](https://github.com/anomalyco/opencode/issues/62096). Keep M2/M3 unmet.

**Rootless Podman confinement smoke (2026-12-05; Linux; synthetic only):** the same OpenCode v2.4.2 binary ran inside a `--network none`, read-only-root container with dropped capabilities, `no-new-privileges`, and only a read-only synthetic mirror mounted. An adjacent original canary was not mounted; writes to the mirror and a fetch to an external IP failed. The loopback gate accepted two transformed/signed requests with the hook and rejected two raw-canary requests after plugin removal. This verifies these container primitives for this harness only. It does not connect Rune or Hacienda, allow a mediated external provider, validate production relay identity (the synthetic HMAC key is shared with the CLI/plugin process), cover host sockets/IPC or malicious same-namespace processes, or qualify another OS. M2 remains unmet.

**Split-network relay probe (Linux; synthetic only; spike commit `3a0387db0`):** the CLI container runs on an internal Podman network shared only with a separate relay. The relay also joins a second internal network containing the fake provider; the CLI cannot reach the provider's IP or the public network. With the privacy plugin absent, the CLI sent two requests containing `RAW_CANARY_PERSON` to the relay; the relay transformed both locally and the provider received `PERSON_TOKEN_1` twice and zero raw canaries (`relay: requests=2, transformed=2, rawAtRelay=2, upstreamErrors=0; provider: requests=2, rawCanaries=0, pseudonymizedCanaries=2`). This removes the shared HMAC key from this probe and demonstrates network segmentation plus relay-owned transformation to a local fake provider. It is still a single-marker replacement, not Hacienda detection, and does not prove external provider egress, Rune launch, OAuth, other request paths, or OSes. It does not change the earlier finding that raw prompts can reach the local relay; keep M2/M3 unmet until Hacienda is inside the relay and complete path coverage is proven. Reproduce with `OPENCODE_BIN="$(command -v opencode)" bash prototypes/privacy-egress-gate/run-network-split.sh` on branch [spike/privacy-egress-gate](https://github.com/jamon8888/opencode-rune/tree/spike/privacy-egress-gate).

**Hacienda-backed relay probe (2026-12-05; Linux; synthetic only; PR commit `e2d4ab222`, also on the spike branch):** the CLI could reach only the relay; direct connections to Hacienda, the fake provider and the public network failed. A standalone `/v1/pii/redact` call on the same candidate binary/model pseudonymized the synthetic person, email and phone, preserved the JSON message array, and returned in 8.4 s (`entity_count=3`). A direct size sweep with the same JSON shape redacted all three canaries at 470 characters (36.2 s), but left the trailing person canary at 598 characters while removing the email and phone. Source inspection found that Hacienda passes the full string to Xberg GLiNER2, whose Candle pipeline caps encoded input at `encoder.config.max_position_embeddings` and filters suffix token positions without an incomplete-input error. Hacienda's current PII pipeline does not chunk before calling the detector; this likely explains the threshold result and is tracked in Hacienda [#203](https://github.com/jamon8888/hacienda-engine/issues/203). In the initial aggregate-payload CLI attempt, the relay audit at interruption showed `requests=5`, `haciendaCalls=5`, `redactionErrors=4`, `lastRemainingKinds=["person"]`, `transformed=0`; the fake provider received zero requests. That version proved only fail-closed handling of the observed canary; the later per-message result is below. Reproduce with `HACIENDA_BIN=<candidate-binary> HACIENDA_MODEL_DIR=<local-gliner-checkpoint> OPENCODE_BIN="$(command -v opencode)" bash prototypes/privacy-egress-gate/run-hacienda-network-split.sh` on [the spike branch](https://github.com/jamon8888/opencode-rune/tree/spike/privacy-egress-gate). This is not a Rune integration, does not prove external provider egress or all request paths, and does not qualify non-Linux systems; M2/M3 remain unmet.

**Per-message Hacienda relay probe (2026-12-05; Linux; synthetic only; PR commit `4e8cdcd9f`, latest probe assertion `57b0769f8`, spike branch `spike/privacy-egress-gate`):** the relay sends each `messages[].content` to Hacienda separately, then restores the original message structure with redacted content. The full OpenCode CLI command exited 0; audit: `requests=2`, `transformed=2`, `rawAtRelay=2`, `haciendaCalls=4`, `haciendaEntities=18`, `redactionErrors=0`; fake provider: `requests=2`, `rawCanaries=0`, `pseudonymTokens=8`. The harness also makes two successive redaction calls and asserts the same person receives the same pseudonym. This establishes a successful text-only CLI-to-local-Hacienda-to-fake-provider path for this short synthetic prompt. It does not fix silent truncation for an individual message exceeding GLiNER2's sequence limit; Hacienda [#203](https://github.com/jamon8888/hacienda-engine/issues/203) remains a release blocker until long messages are chunked or rejected explicitly. No Rune UI/supervisor, OAuth, tool/MCP, multimodal, real provider or cross-platform path is proven; M2/M3 remain open.

**Codex and Claude CLI relay probe (2026-12-05; Linux; synthetic only; spike commit `cb5a27ad6` on `spike/privacy-egress-gate`):** installed Codex CLI 0.173.0 sent one Responses API request and Claude Code 2.1.330 sent one Anthropic Messages request through the same isolated relay. The relay sent nine text-content fields to the Hacienda candidate binary and GLiNER2 model; both CLI commands exited 0. The fake provider streamed protocol-shaped SSE responses through the relay to both clients. Positive-path audit: 2 transformed requests, 9 Hacienda calls, 0 redaction errors; fake provider: 2 requests, 0 raw canaries, 15 pseudonym tokens. The probe then confirmed fail-closed behavior: a raw canary in an unsupported metadata field and Hacienda going offline each returned HTTP 502; neither increased provider requests. Final audit: `requests=4`, `transformed=2`, `rawAtRelay=4`, `haciendaCalls=11`, `redactionErrors=2`; fake provider remained at `requests=2`, `rawCanaries=0`, `pseudonymTokens=15`. The CLIs had temporary empty HOME/config directories and synthetic API keys, no mounted OAuth credentials, no real account, and no public provider; their only network route was the relay. Reproduce with `HACIENDA_BIN=<candidate-binary> HACIENDA_MODEL_DIR=<local-gliner-checkpoint> bash prototypes/privacy-egress-gate/run-cli-hacienda-split.sh` on the spike branch. This verifies protocol compatibility and fail-closed relay behavior for these short synthetic text cases, not direct custom endpoints, Rune integration, OAuth ownership, tools/MCP, files/images, non-text fields generally, auxiliary APIs, real providers, or other OS. M2/M3 remain open, and Hacienda [#203](https://github.com/jamon8888/hacienda-engine/issues/203) still blocks long-message assurance.

**Out of scope:** remote Rune servers, arbitrary external CLI sessions, and administrators with control of the host.

### PS-4 — Mediate Codex requests under an approved auth route

**Part of:** Wayfinder #2, gate M3
**Depends on:** PS-3; a documented Codex route that does not violate the chosen token-ownership policy. M0 approval is required before testing with an actual account or real data; fake-provider work may use synthetic data before then.

**Codex auth-path feasibility (2026-12-05; Codex CLI 0.173.0; synthetic runtime probe):** source confirms the first-party ChatGPT auth path is selected when `requires_openai_auth = true` and `env_key`, `experimental_bearer_token`, `auth`, and `aws` are absent ([provider auth predicate](https://github.com/openai/codex/blob/rust-v0.173.0/codex-rs/model-provider/src/provider.rs)). A fabricated `auth.json` is recognized as a ChatGPT login. The corrected runner uses Codex's local `model_catalog_json` (generated by `codex debug models`), a custom provider pointing to a local fake Responses endpoint, `requires_openai_auth = true`, and a separate local gateway token in `env_http_headers`. On an internal Podman network, Codex CLI completed one Responses turn (`exit=0`, `turn.completed`); the fake provider observed exactly one request with a Bearer header, `ChatGPT-Account-ID`, and the gateway token (`requests=1`, `authBearer=1`, `accountId=1`, `gatewayToken=1`). Only header presence was counted; values and request bodies were not recorded. Public egress was blocked and no host credentials were mounted. This establishes the synthetic first-party credential-forwarding mechanics to a custom endpoint, not a valid OAuth exchange, token acceptance/entitlement, supplier authorization, Hacienda compatibility, or Rune integration. Diagnostic tracing also observed connection attempts to the `chatgpt.com` origin; their paths and payloads were not established, and the internal network blocked them. Treat those as uncovered auxiliary calls. No real account token or matter data may be inspected, captured, persisted, or transmitted before M0 explicitly approves the exact route. ([Codex 0.173.0 local catalog config](https://github.com/openai/codex/blob/rust-v0.173.0/codex-rs/app-server/tests/suite/v2/history_notes_extension.rs))

**Acceptance criteria**

- Rune-managed Codex sessions use exactly one approved OAuth/BYOK flow; no undocumented extraction or persistence of CLI credentials occurs.
- Captures cover primary prompts, title, compaction, generation, tool calls/results, files and images, errors, retry, and fallback for every enabled transport.
- Stateless `experimental.generate.text` and any other request path that does not invoke the session hooks are either independently mediated or refused in protected mode; a hook configured for normal sessions does not count as coverage.
- Every outbound body is inspected after local pseudonymization; raw canaries are absent from provider captures. Uninspectable requests and provider errors fail closed.
- Direct provider access, remote server sessions, and CLI sessions outside PS-3 cannot report protected status.
- A fresh session verifies context continuity through pseudonym tokens while the original-to-token map stays local.

**Stop condition:** if the required OAuth flow forces Rune to handle credentials against the approved policy, disable that Codex mode; do not substitute a gateway silently.

### PS-5 — Mediate Claude Code requests under an approved auth route

**Part of:** Wayfinder #2, gate M3
**Depends on:** PS-3; a provider-authorized auth route. M0 approval is required before testing with an actual account or real data; fake-provider work may use synthetic data before then.

**Acceptance criteria**

- The supported Claude authentication route is approved for this product and account type. Claude.ai subscription credentials are never collected or relayed by Hacienda.
- Captures cover prompts, title/summary/compaction, tools and MCP, files/images, errors, retries, and fallback for every enabled transport.
- Stateless `experimental.generate.text` and any other request path that does not invoke the session hooks are either independently mediated or refused in protected mode; a hook configured for normal sessions does not count as coverage.
- Every outbound body is inspected after local pseudonymization; raw canaries are absent from provider captures. Unsupported routes fail closed.
- Direct provider access, remote server sessions, and CLI sessions outside PS-3 cannot report protected status.
- A fresh session verifies context continuity through matter-scoped pseudonyms while the original-to-token map stays local.

**Stop condition:** if no approved route can preserve the user's intended Claude auth without prohibited credential mediation, Claude stays unavailable in protected mode.

### PS-6 — Security review and synthetic pilot

**Part of:** Wayfinder #2, gate M4
**Depends on:** PS-1–PS-5 on the selected platforms/providers; firm approval recorded

**Acceptance criteria**

- Threat model covers prompt injection, tool exfiltration, process/IPC escape, logs/crashes, backups, deletion, key rotation/loss, updates, and malicious or malformed documents.
- Independent reviewer reproduces the supported-path and bypass checks from a clean install using synthetic matter data.
- Incident response, revocation, purge, backup restore, and update rollback are exercised and documented.
- The UI and docs distinguish local processing, provider-approved transmission, and non-protected sessions; no “zero leak,” “anonymous,” or absolute-safety claim is made.
- A real-matter pilot begins only after explicit firm authorization and written supplier approval for that matter's data class.

## Current ticket handling

- Keep #12 open: CLI fake-provider captures prove routing only; the raw prompt canary and uncovered secondary calls prevent an egress claim.
- Keep #13 open: Podman proves a Linux mirror primitive only; Rune-managed launch and complete process confinement are missing.
- Keep #14 open: Hacienda candidate fixes the observed DTO/OCR leaks locally, but is unpublished and M1 still lacks legacy content disposition and durable RAG evidence.
- PS-4 #16: keep open. A synthetic ChatGPT login completed one custom-provider Responses call and forwarded the synthetic Bearer, account ID, and local gateway token. This does not validate real OAuth, provider authorization, Rune sessions, or complete egress: diagnostic traces show unenumerated `chatgpt.com` auxiliary connection attempts, and tool/file/stateless paths remain uncovered.
- PS-5 #20: keep open. Claude Code's native Hacienda Messages route is incompatible with the tested CLI request shape (HTTP 400 before the fake provider); do not call it supported until Hacienda validates a compatible strict contract. This does not resolve whether an approved route can retain Claude.ai OAuth without credential mediation.
- Do not generate the supplied 33-issue backlog wholesale. The six reviewed tickets are open on `jamon8888/opencode-rune`: PS-1 #15, PS-2 #17, PS-3 #19, PS-4 #16, PS-5 #20, and PS-6 #18. Their GitHub `blocked by` dependencies are recorded; each body links to map #2, which lists them. PS-1 is blocked by #14; PS-2 by PS-1; PS-3 by PS-1/PS-2; PS-4 and PS-5 by PS-3 and supplier decision #11; PS-6 by PS-1–PS-5 and #11. Only independent synthetic work may proceed before M0; issue creation does not satisfy any release gate.

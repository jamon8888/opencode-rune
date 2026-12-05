# Privacy Shield reference package

These files preserve the supplied Privacy Shield design inputs for future OpenCode Rune work. They are reference material only; the starter plugin is under `reference/opencode/` and is **not** installed or loaded by this repository.

- [`reference/PRD_privacy_claude_codex_opencode.pdf`](reference/PRD_privacy_claude_codex_opencode.pdf): product requirements and proposed backlog.
- [`reference/Architecture_pseudonymisation_reversible_locale.pdf`](reference/Architecture_pseudonymisation_reversible_locale.pdf): target architecture and integration lanes.
- [`reference/PRD_privacy_backlog.csv`](reference/PRD_privacy_backlog.csv): proposed 33-issue backlog.
- [`reference/opencode/`](reference/opencode/): supplied OpenCode starter plugin.

The original drop also contained Claude/Codex overlays and document-generation sources; those are outside this fork's integration scope and remain in the original package. Do not run its bulk issue-generation script. Use the [Wayfinder map](https://github.com/jamon8888/opencode-rune/issues/2) to validate scope and decisions before implementation.

## Initial compatibility findings

Checked against this repository's plugin contract and the Hacienda Engine checkout available on the VPS on 2026-12-03. Recheck these facts when taking a Wayfinder ticket:

- Rune's plugin contract is 1.15. The starter manifest declares 1.5 but calls `Composer.Text()` and `Composer.SetText()`, both introduced in 1.14.
- The current plugin API exposes an explicit composer command, but no general hook that can intercept every outgoing prompt. The starter's `/privacy:send` command rewrites the composer; it does not guarantee that every provider request is pseudonymized.
- The starter calls Hacienda routes `/v1/extract` and `/v1/collections/query`. Those routes are absent from the checked-out API. Hacienda exposes `POST /v1/pii/redact`, `POST /v1/pii/reveal`, and `POST /v1/rag/collections/{name}/retrieve`; compare request/response DTOs before wiring the client.
- The package README calls the PRD v2.0, while the included PRD PDF identifies itself as v1.0.

These are findings for planning, not acceptance of the package's security claims. The `Privacy Shield local` Wayfinder map tracks the decisions and evidence needed before implementation.

## Agent handoff

For the bounded implementation specs, release gates, dependencies, and acceptance criteria derived from Wayfinder #2 and issues #11–#14, read [`implementation-specs.md`](implementation-specs.md) before opening or implementing a Privacy Shield ticket. Treat its ticket bodies as drafts until their gates pass.

## Server-side integration boundary

The desktop plugin contract above is not the provider-send boundary. Rune launches or connects to a separate `opencode serve --service` CLI; provider requests leave from that server. A Rust desktop feature or composer command cannot guarantee that an external or remote server pseudonymizes its requests.

The current OpenCode server plugin docs already describe `http.request` for native HTTP provider requests and `experimental.ws.send` for outbound WebSocket frames. They cover the documented session request kinds `primary`, `compaction`, `title`, and `generate`. The WebSocket hook remains experimental. See [Effect plugin session hooks](https://github.com/anomalyco/opencode/blob/dev/services/site/src/docs/content/build/plugins/effect.mdx) and [their event types](https://github.com/anomalyco/opencode/blob/dev/packages/plugin/src/effect/session.ts).

These hooks are only a request-rewrite seam, not a hard egress boundary. Upstream handlers do not wait for plugins to load and can run without a hook; an open upstream issue also reports that stateless `experimental.generate.text` bypasses session request hooks. A server-side Hacienda adapter alone therefore cannot guarantee privacy. Any candidate needs an independent fail-closed control that blocks provider egress until the required hook is active and refuses every uncovered route or transport. Rune must only claim protection when the connected server reports an enforceable privacy capability. The Rune fork’s existing upstream sync tracks `anomalyco/opencode-rune`; it does not update the separate `anomalyco/opencode` server.

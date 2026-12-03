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

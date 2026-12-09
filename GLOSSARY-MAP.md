# OpenCode (Rune) glossary map

Read the repository-wide glossary and applicable ADRs first. Then consult only the context docs for the code being changed; do not load every crate's documentation for a narrow task.

| Context | Entry points | Start with |
| --- | --- | --- |
| Desktop shell and app wiring | `apps/desktop/` | `ARCHITECTURE.md`, `apps/desktop/README.md` |
| Web and installer | `apps/web/`, `apps/installer/` | Their component READMEs and root build scripts |
| Browser and office sidecars | `apps/browser-engine/`, `apps/office-engine/` | Sidecar READMEs and protocol crates |
| Reusable features | `features/*/` | `ARCHITECTURE.md` feature boundaries and the owning crate README |
| Runtime, kernel, server and storage | `crates/opencode-*`, `crates/session-view/` | `ARCHITECTURE.md` dependency map and crate docs |
| Embeddable UI and client libraries | `crates/opencode-ui/`, `crates/opencode-kit/`, `crates/rune-parts/`, `crates/terminal/`, `crates/browser-pane/`, `crates/office-preview/` | The crate README and its public API docs |
| Plugins | `plugins/` | `plugins/opencode.d.ts`, plugin examples, and `ARCHITECTURE.md` |
| Fork and upstream synchronization | `.github/`, `docs/upstream-sync/` | `AGENTS.md`, workflow docs, and the current sync ledger |

Create context glossaries and ADRs lazily when domain language or a design decision is actually settled. Workspace-wide ADRs belong in `docs/adr/`; focused decisions belong beside the context when that convention is established.

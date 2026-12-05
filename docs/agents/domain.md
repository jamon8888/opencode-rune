# Domain docs

This repository is a Rust workspace with several app, feature, and library contexts. Start at [`GLOSSARY-MAP.md`](../../GLOSSARY-MAP.md), then read only the context glossary and architecture decisions that apply to the requested change.

## Before exploring

- Read the root `GLOSSARY-MAP.md` and follow the relevant entry.
- Read applicable records under `docs/adr/` and any context-specific `docs/adr/` directory named by the map.
- If a context glossary or ADR directory does not exist, proceed without creating one preemptively. Use the domain-modeling skill when a term or decision is actually resolved.
- Keep cross-context and workspace-wide vocabulary in a root `GLOSSARY.md`; keep focused vocabulary beside its owning crate, feature, or app when that context needs its own terms.

## Vocabulary and decisions

Use glossary terms in issues, code, and documentation. If a proposed change conflicts with an ADR, name the ADR and explain the conflict before changing the design.

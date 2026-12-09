<!-- codemap:fingerprint:0ba77b6e2fc946cdbd25c5f1a2023819b9374baf241368802ebcf2a4f54a4f92 -->
# Code map — ps5-auth-route

> **Generated file.** Rebuilt from the working tree and the basemind index by
> `codemap.sh generate`. Do not edit by hand. The Orca automation
> "Refresh CODEMAP" keeps this current fleet-wide.

## Read this first

- This is the live, agent-facing snapshot of the code. Read it before opening source files.
- Query the index instead of grepping the tree:
  `basemind code outline <path>`, `basemind code symbols --name <name>`,
  `basemind code grep <pattern>`, `basemind code refs <name>`,
  `basemind docs search "<concept>"`.
- Refresh one repo with `codemap generate --root <repo>`; all Orca targets with `codemap fleet`.

## Repository at a glance

- **Files:** 1810 · **Lines:** 526410 · **Bytes:** 21778746
- **Working tree:** 0 non-clean path(s)
- **HTTP routes:** 0 across 0 files ()

### Languages

| Language | Files | Lines | Bytes |
|---|---:|---:|---:|
| rust | 1596 | 467778 | 19448483 |
| javascript | 112 | 34432 | 1295909 |
| typescript | 16 | 13597 | 560997 |
| bash | 57 | 6241 | 280184 |
| powershell | 15 | 1996 | 93433 |
| python | 9 | 1840 | 79634 |
| wgsl | 3 | 343 | 12829 |
| swift | 1 | 157 | 5781 |
| sql | 1 | 26 | 1496 |

### Layout

| Path | Files | Lines | Language |
|---|---:|---:|---|
| `apps` | 670 | 188172 | rust |
| `crates` | 622 | 174210 | rust |
| `features` | 365 | 113179 | rust |
| `plugins` | 83 | 38488 | javascript |
| `scripts` | 38 | 6622 | javascript |
| `.github` | 22 | 4018 | bash |
| `perf` | 6 | 750 | typescript |
| `docs` | 1 | 717 | javascript |
| `prototypes` | 3 | 254 | javascript |

### Build manifests

| Manifest | Ecosystem | Workspace members |
|---|---|---|
| `Cargo.toml` | cargo | 64: apps/desktop, apps/desktop-library, apps/desktop-thin, apps/installer, apps/web, features/annotations, features/composer-input, features/connect, features/dictation, features/egg, features/files, features/find, features/history, features/inbox, features/mcp, features/mentions, features/narrow, features/notifications, features/office, features/open-in, features/panels, features/projects, features/restore, features/review, features/session-menu, features/settings, features/subagents, features/switcher, features/tab-groups, features/terminal-surface, features/timeline-extras, features/tips, features/updater, features/workspace-tools, crates/authenticode, crates/browser-extensions, crates/browser-pane, crates/browser-policy, crates/harness-log, crates/hex-client, crates/net-trust, crates/office-protocol, crates/opencode-code-view, crates/opencode-i18n, crates/opencode-kernel, crates/opencode-kit, crates/opencode-platform, crates/opencode-plugin-runtime, crates/opencode-plugin-spec, crates/opencode-runtime, crates/opencode-search, crates/opencode-servers, crates/opencode-storage, crates/opencode-ui, crates/otlp-lite, crates/project-icon, crates/rune-drive, crates/rune-parts, crates/session-view, crates/tar-zst, crates/terminal, crates/update-delta, crates/ureq-web, crates/win-install |

### Entry points (first 50)

| Kind | Name | Path |
|---|---|---|
| lib | opencode_browser_engine | `apps/browser-engine/src/lib.rs` |
| bin | opencode-browser-engine | `apps/browser-engine/src/main.rs` |
| bin | opencode_browser_engine_helper | `apps/browser-engine/src/bin/opencode_browser_engine_helper.rs` |
| build | null | `apps/browser-engine/build.rs` |
| lib | opencode_desktop_app | `apps/desktop-library/src/lib.rs` |
| build | null | `apps/desktop-library/build.rs` |
| bin | opencode-desktop-thin | `apps/desktop-thin/src/main.rs` |
| build | null | `apps/desktop-thin/build.rs` |
| lib | opencode_desktop | `apps/desktop/src/lib.rs` |
| bin | opencode-desktop | `apps/desktop/src/main.rs` |

### Largest files (top 10)

| Path | Lines |
|---|---:|
| `plugins/opencode.d.ts` | 11391 |
| `plugins/browser/init.js` | 3087 |
| `crates/browser-pane/src/client/mod.rs` | 1495 |
| `apps/browser-engine/src/engine.rs` | 1485 |
| `apps/browser-engine/src/extensions/cdp.rs` | 1483 |
| `apps/browser-engine/src/handlers.rs` | 1473 |
| `apps/browser-engine/src/context.rs` | 1458 |
| `apps/browser-engine/src/extensions/mod.rs` | 1428 |
| `apps/browser-engine/src/engine/extensions.rs` | 1362 |
| `apps/browser-engine/src/cdp_ledger.rs` | 1360 |

### Most imported (top 10)

| Path | Importers |
|---|---:|
| `apps/desktop/src/lib.rs` | 403 |
| `crates/opencode-kit/src/model/mod.rs` | 272 |
| `crates/opencode-kit/src/client.rs` | 161 |
| `crates/opencode-ui/src/palette.rs` | 148 |
| `crates/opencode-i18n/src/lib.rs` | 129 |
| `crates/session-view/src/lib.rs` | 119 |
| `crates/opencode-kit/src/servers/mod.rs` | 118 |
| `apps/desktop/src/stories/mod.rs` | 80 |
| `apps/desktop/src/plugin_host/mod.rs` | 73 |
| `crates/opencode-kernel/src/lib.rs` | 63 |

### Naming conventions

| Language | File case | Symbol cases |
|---|---|---|
| rust | snake_case (100%) | const=SCREAMING_SNAKE_CASE, enum=PascalCase, function=snake_case, impl=PascalCase, module=snake_case, struct=PascalCase, trait=PascalCase, type=PascalCase |
| javascript | kebab-case (90%) | const=SCREAMING_SNAKE_CASE, function=camelCase |
| bash | kebab-case (100%) |  |
| typescript | kebab-case (100%) | const=SCREAMING_SNAKE_CASE, field=camelCase, function=camelCase, interface=PascalCase, method=PascalCase, type=PascalCase |
| powershell | kebab-case (100%) |  |
| python | kebab-case (80%) | const=SCREAMING_SNAKE_CASE, function=snake_case |
| swift | - | unknown=camelCase |

### Recent commits (top 10)

- `b24e67ac3e93` docs: qualify Claude subscription gateway condition
- `7fd053468892` docs: refresh code map after PS-5 research
- `1e8405424792` docs: qualify Claude gateway credential precedence
- `3c6ad3e9b982` docs: record Anthropic gateway policy limits
- `3645c1c22434` docs: resolve PS-5 Claude auth route feasibility
- `8093ac4d735c` docs: record headless Codex OAuth blocker
- `974d711bf22e` docs: record PS-6 fail-closed replay
- `ac2505ff7caf` docs: clarify Codex gateway OAuth boundary
- `3e08de54bcb9` docs: link Hacienda spreadsheet remediation
- `f1ff70117bb8` docs: track Hacienda spreadsheet advisory

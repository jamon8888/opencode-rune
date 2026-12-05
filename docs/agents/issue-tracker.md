# Issue tracker: GitHub

Issues and Wayfinder maps for this fork live in GitHub Issues on [`jamon8888/opencode-rune`](https://github.com/jamon8888/opencode-rune). The local `origin` remote points to `anomalyco/opencode-rune`, so always pass `--repo jamon8888/opencode-rune` to `gh` commands that read or write issues.

## Conventions

- Create an issue with `gh issue create --repo jamon8888/opencode-rune --title "..." --body "..."`.
- Read an issue with `gh issue view <number> --repo jamon8888/opencode-rune --json number,title,body,labels,comments`.
- List issues with `gh issue list --repo jamon8888/opencode-rune` and the needed state/label filters.
- Comment, label, or close with the matching `gh issue` command and `--repo jamon8888/opencode-rune`.
- **PRs as a request surface: no.** External PRs are not part of triage unless this file is deliberately changed.

## Wayfinding operations

- **Map:** one issue labelled `wayfinder:map`; it indexes decisions and open child issues.
- **Child ticket:** create with the matching `wayfinder:research`, `wayfinder:prototype`, `wayfinder:grilling`, or `wayfinder:task` label, then link it as a sub-issue of the map. If GitHub sub-issues are unavailable, add `Part of #<map>` at the top of the child body and list it in the map.
- **Blocking:** use GitHub's native issue dependencies. A ticket is unblocked when every blocker is closed.
- **Claim:** assign the ticket to the driving developer before starting work.
- **Resolve:** comment with the answer, close the ticket, then add a one-line linked gist to the map's Decisions so far.

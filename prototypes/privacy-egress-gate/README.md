# PS-3 synthetic Linux supervisor probe

This is a manual, synthetic-only Podman launcher. It does not integrate with Rune or establish protected mode. It mounts a fabricated document mirror read-only, gives the CLI a fresh temporary HOME/XDG tree, drops the host environment, and gives the CLI an internal network whose only route is the Hacienda-backed relay. A temporary identity file checks launch plumbing only; it is not an authenticated supervisor identity.

Requirements: rootless Podman, the `opencode` CLI, a local Hacienda executable with the protected PII routes, and a local GLiNER2 checkpoint. The fixture uses fabricated values only. Supply Hacienda paths explicitly:

```sh
HACIENDA_BIN=/path/to/hacienda \
HACIENDA_MODEL_DIR=/path/to/gliner2-pii \
OPENCODE_BIN="$(command -v opencode)" \
bash prototypes/privacy-egress-gate/run-ps3-linux-supervisor.sh
```

The runner refuses to launch the CLI unless Hacienda responds to its authenticated configuration endpoint and the relay audit endpoint is reachable. Inside the CLI container, the synthetic identity file must match the session marker; the mirror must be readable and not writable; the original, synthetic credential, and host socket must be absent; direct provider, Hacienda, and public-IP requests must fail. The CLI is given an explicit config file with a synthetic OpenAI-compatible provider, a 90-second timeout, and a 5-second kill grace period. On CLI success the script checks Hacienda-offline fail-closed behavior, unchanged provider count, absence of raw canaries at the fake provider, and presence of pseudonym tokens. EXIT/INT/TERM/HUP cleanup removes the temporary tree and all Podman containers and networks.

## VPS evidence (6 Dec 2026)

- Hacienda `0.1.0` built at `/srv/jamin/orca/workspaces/hacienda-engine/fix-calamine-advisory/target/release/hacienda`; the pinned checkpoint exists at `/srv/jamin/.cache/hacienda-secrecy-client/gliner2-pii/model.safetensors`.
- Rootless Podman is available. Its default systemd cgroup manager fails with an sd-bus interactive-auth error; `/tmp/ps3-podman-cgroupfs` selects the cgroupfs manager and preserves `--pids-limit=96`. Docker socket access is unavailable.
- Isolation checks passed: mirror read-only; source, synthetic credential, and host socket absent; direct provider, direct Hacienda, and internet requests denied.
- OpenCode CLI `v2.4.2` starts with the explicit config (confirmed by `opencode debug config`), but `opencode run` remains on `/api/event` and submits no request to the relay within the 90-second bound. The relay and provider audit counters remain zero. Disabling the models.dev fetch and enabling `--auto` did not change this result. Cleanup completed.
- Consequently, the successful pseudonymized request and Hacienda-outage assertions have **not** been demonstrated on this VPS. The previous reference run also timed out before those assertions.

This is partial evidence for Linux container primitives only. It does not prove authenticated supervisor identity, server switching, crash recovery, UI integration, non-Linux support, or full route/tool coverage. It is not production or protected-mode code. Do not use real credentials, documents, or provider accounts.

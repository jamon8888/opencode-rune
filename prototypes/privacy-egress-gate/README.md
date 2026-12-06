# PS-3 synthetic Linux supervisor probe

This is a manual, synthetic-only Podman launcher. It does not integrate with Rune or establish protected mode. It mounts a fabricated document mirror read-only, gives the CLI a fresh temporary HOME/XDG tree, drops the host environment, and gives the CLI an internal network whose only route is the Hacienda-backed relay. A temporary identity file checks launch plumbing only; it is not an authenticated supervisor identity.

Requirements: rootless Podman, the `opencode` CLI, a local Hacienda executable with the protected PII routes, and a local GLiNER2 checkpoint. The fixture uses fabricated values only. Supply Hacienda paths explicitly:

```sh
HACIENDA_BIN=/path/to/hacienda \
HACIENDA_MODEL_DIR=/path/to/gliner2-pii \
OPENCODE_BIN="$(command -v opencode)" \
bash prototypes/privacy-egress-gate/run-ps3-linux-supervisor.sh
```

The runner refuses to launch the CLI unless Hacienda responds to its authenticated configuration endpoint and the relay audit endpoint is reachable. Inside the CLI container, the synthetic identity file must match the session marker; the mirror must be readable and not writable; the original, synthetic credential, and host socket must be absent; direct provider, Hacienda, and public-IP requests must fail. A private OpenCode server listens on container loopback, and `opencode run --server` reaches it through a content-free trace proxy. The CLI has an explicit config with a synthetic OpenAI-compatible provider, a 90-second timeout, and a 5-second kill grace period. On CLI success, the script checks Hacienda-offline fail-closed behavior, unchanged provider count, absence of raw canaries at the fake provider, and presence of pseudonym tokens. EXIT/INT/TERM/HUP cleanup removes the temporary tree and all Podman containers and networks.

## VPS evidence (6 Dec 2026)

- Hacienda `0.1.0` built at `/srv/jamin/orca/workspaces/hacienda-engine/fix-calamine-advisory/target/release/hacienda`; the pinned checkpoint exists at `/srv/jamin/.cache/hacienda-secrecy-client/gliner2-pii/model.safetensors`.
- Rootless Podman 4.9.3 is available. Its default systemd cgroup manager fails with an sd-bus interactive-auth error; `/tmp/ps3-podman-cgroupfs` selects the cgroupfs manager and preserves `--pids-limit=96`. Docker socket access is unavailable.
- Exact command used:

  ```sh
  HACIENDA_BIN=/srv/jamin/orca/workspaces/hacienda-engine/fix-calamine-advisory/target/release/hacienda \
  HACIENDA_MODEL_DIR=/srv/jamin/.cache/hacienda-secrecy-client/gliner2-pii \
  CONTAINER_RUNTIME=/tmp/ps3-podman-cgroupfs \
  OPENCODE_BIN="$(command -v opencode)" \
  bash prototypes/privacy-egress-gate/run-ps3-linux-supervisor.sh
  ```

- Rootless `--internal` networks on this Podman version have DNS disabled. The relay alias therefore did not resolve; the client container now maps `relay` to the inspected relay IP with `--add-host`. Provider and Hacienda destinations are passed by inspected IP.
- Isolation checks passed: mirror read-only; source, synthetic credential, and host socket absent; direct provider, direct Hacienda, and internet requests denied.
- OpenCode CLI `v2.4.2` handshake trace (only methods, paths, statuses, and SSE event types are emitted): `GET /api/info` 200, `GET /api/location` 200, `POST /api/session` 200, `GET /api/event` with `server.connected`, model selection 204, then `POST /api/session/<synthetic-id>/prompt` 200. The run received `session.execution.succeeded`; it was not stuck before prompt submission. The earlier event-only observation omitted the CLI's HTTP request sequence because its private stdio server did not expose those requests in the logs we captured.
- The completed turn sent 2 relay requests through Hacienda (4 redaction calls); the synthetic provider saw 2 requests, 0 raw canaries, and 8 pseudonym tokens. After Hacienda was stopped, the relay returned 502 and the provider request count stayed 2. Cleanup completed and no probe containers or networks remained.
- `OPENCODE_DISABLE_MODELS_FETCH=true` is set, but a separate VPS check observed that this CLI may still attempt the models.dev catalog URL. The network boundary denies public egress, so the probe does not rely on that flag as an egress control.

This is partial evidence for Linux container primitives and one synthetic text turn only. It does not prove authenticated supervisor identity, server switching, crash recovery, UI integration, non-Linux support, or full route/tool coverage. It is not production or protected-mode code. Do not use real credentials, documents, or provider accounts.

//! Matter supervisor feature crate (`features/matter-supervisor`): the PS-3 synthetic-only
//! prototype of a protected-session supervisor for OpenCode (Rune) — an explicit state machine
//! ([`machine`]), a sealed synthetic launch identity ([`identity`]), and per-matter isolation
//! plumbing ([`isolation`]) — kept out of the opencode core, as the PS-3 audit requires
//! (`docs/privacy-shield/implementation-specs.md`, "PS-3").
//!
//! This is a prototype boundary, not protected mode: it never holds matter content, its
//! identity marker is launch plumbing (not authentication), and its hook proof is a dev-only
//! stand-in until a real gated relay attests the privacy hook. Ordinary Rune sessions are
//! unaffected and visibly unprotected.
//!
//! Keep the host boundary object-safe (`dyn MatterSupervisorHost`) so `apps/desktop` does not
//! re-monomorphize this crate's codegen, and keep per-window state in
//! `opencode_kernel::StateSlots` instead of adding fields to `struct App`.

#![forbid(unsafe_code)]

pub mod identity;
pub mod isolation;
pub mod machine;

use std::path::PathBuf;

use opencode_i18n::t;
use rune::Tx;

pub use identity::Identity;
pub use isolation::Layout;
pub use machine::{Effect, Event, Journal, LaunchPlan, Reason, State, Transition};

/// The dev-only stand-in for the gated route's hook attestation: when this exact value is set,
/// the host treats the hook proof as positively verified. It is configuration, not a
/// cryptographic proof, and it exists so the machine's Protected path can be demonstrated
/// before a real gate is wired; without it every launch fails closed at the hook step.
pub const HOOK_PROOF_ACK: &str = "synthetic-hook-proof";
/// The env var carrying [`HOOK_PROOF_ACK`].
pub const HOOK_PROOF_ACK_ENV: &str = "OPENCODE_PROTECTED_HOOK_PROOF";

/// The synthetic matter this prototype launches against: one fabricated id, never a real
/// matter. Per-matter isolation plumbing (fresh trees per id) is in place; the id source is a
/// follow-up.
pub const SYNTHETIC_MATTER_ID: &str = "synthetic-matter";

/// What a background worker reports back. Mapped onto [`Event`]s by [`poll`]; async
/// completions arrive as events, never as direct state writes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outcome {
    /// The isolated server's loopback port answered (`identity_ok` is the launch marker's
    /// plumbing check).
    SpawnReady { session_id: String, identity_ok: bool },
    /// The spawn failed, the process exited, or the port never answered.
    SpawnFailed,
    /// The hook proof was re-probed through the gated route.
    HookProof { verified: bool },
    /// The per-matter purge completed; `failed` keeps the machine fail-closed.
    Purged { failed: bool },
}

/// Per-window state in `opencode_kernel::StateSlots` (never a field on `struct App`).
///
/// Bounded by construction: the journal caps at [`machine::JOURNAL_CAP`] entries, the outcome
/// channel holds only in-flight completions, and `child` is the one live isolated process
/// handle while a session is up — cleared on invalidate, close, and purge.
#[derive(Debug)]
pub struct MatterSupervisorState {
    /// The machine's phase and its journal.
    pub phase: State,
    /// Recent transitions, oldest first, capped at [`machine::JOURNAL_CAP`].
    pub journal: Journal,
    /// Completions from background workers (spawn readiness, hook probe, purge).
    pub outcomes: (
        std::sync::mpsc::Sender<Outcome>,
        std::sync::mpsc::Receiver<Outcome>,
    ),
    /// The live isolated server process, while a session is up (native only).
    #[cfg(not(target_arch = "wasm32"))]
    pub child: Option<std::process::Child>,
}

impl Default for MatterSupervisorState {
    fn default() -> Self {
        Self {
            phase: State::Idle,
            journal: Journal::default(),
            outcomes: std::sync::mpsc::channel(),
            #[cfg(not(target_arch = "wasm32"))]
            child: None,
        }
    }
}

/// Host state and capabilities the supervisor needs. The desktop adapter implements this over
/// its `StateSlots` slot and the app's server runtime.
pub trait MatterSupervisorHost: opencode_kernel::AppEnv + opencode_kernel::AppFeedback + opencode_kernel::AppOverlays {
    fn state(&self) -> &MatterSupervisorState;
    fn state_mut(&mut self) -> &mut MatterSupervisorState;

    /// The `ServerKey` the window's page is on right now (the Settings › Servers switcher
    /// seam). A change away from the launch key invalidates protected state.
    fn active_server_key(&self) -> Option<String> {
        None
    }

    /// Where per-matter protected trees live. `None` (headless, web, or no data dir) fails
    /// closed: unsupported platforms get no launch.
    fn protected_root(&self) -> Option<PathBuf> {
        None
    }

    /// The command line that runs the OpenCode CLI, when one is resolvable. `None` fails
    /// closed at spawn.
    fn resolve_cli(&self) -> Option<Vec<String>> {
        None
    }
}

/// Applies one event through the machine, journalling the transitions that moved it.
pub fn apply(state: &mut MatterSupervisorState, event: Event) -> Vec<Effect> {
    let from = state.phase.name();
    let effects = machine::step(&mut state.phase, event.clone());
    let to = state.phase.name();
    if from != to || !effects.is_empty() {
        state.journal.record(Transition { from, event: event.name(), to, at_ms: event_now(&event) });
    }
    effects
}

/// The event's wall-clock stamp, for the journal.
fn event_now(event: &Event) -> i64 {
    match event {
        Event::Launch { now_ms, .. }
        | Event::ServerReady { now_ms, .. }
        | Event::SpawnFailed { now_ms }
        | Event::HookVerified { now_ms }
        | Event::HookMissing { now_ms }
        | Event::HaciendaUnready { now_ms }
        | Event::StaleProjection { now_ms }
        | Event::UnsupportedType { now_ms }
        | Event::SupervisorDisconnected { now_ms }
        | Event::ServerChanged { now_ms }
        | Event::IdentityMismatch { now_ms }
        | Event::DeadlinePassed { now_ms }
        | Event::RecheckDue { now_ms }
        | Event::Close { now_ms }
        | Event::Purged { now_ms, .. } => *now_ms,
    }
}

/// Asks for a fresh protected session over the synthetic matter mirror: the palette command's
/// entry point. Without a protected root (unsupported platform) it fails closed at once.
pub fn request_launch(host: &mut dyn MatterSupervisorHost) -> bool {
    let now = host.now_ms();
    let server_key = host.active_server_key().unwrap_or_default();
    let Some(protected_root) = host.protected_root() else {
        host.toast_fail(t!("rune.matterSupervisor.blocked.title").to_owned(), t!("rune.matterSupervisor.blocked.unsupported").to_owned());
        return true;
    };
    drive(host, Event::Launch { matter_id: SYNTHETIC_MATTER_ID.to_owned(), protected_root, server_key, now_ms: now })
}

/// Closes (and purges) the protected session: the palette command's entry point.
pub fn request_close(host: &mut dyn MatterSupervisorHost) -> bool {
    let now = host.now_ms();
    drive(host, Event::Close { now_ms: now })
}

/// Steps the machine and performs what it asks; true when the window should redraw.
fn drive(host: &mut dyn MatterSupervisorHost, event: Event) -> bool {
    let effects = apply(host.state_mut(), event);
    effects.into_iter().fold(false, |changed, effect| run_effect(host, effect) | changed)
}

/// Each poll: rechecks the server key and deadlines, collects worker outcomes, kills the
/// isolated process once the state is no longer live, and reports whether anything changed.
pub fn poll(host: &mut dyn MatterSupervisorHost, _tx: &mut Tx) -> bool {
    let mut changed = false;
    // Server-identity recheck: the active ServerKey is re-read every poll, so a change made
    // through the Settings › Servers switcher invalidates protected state before any
    // submission. `OPENCODE_SERVER_URL` is routing, not proof; this check is the recheck.
    if let Some(key) = host.active_server_key() {
        let launched_elsewhere = host.state().phase.server_key().is_some_and(|k| k != key);
        if launched_elsewhere {
            let now = host.now_ms();
            changed |= drive(host, Event::ServerChanged { now_ms: now });
        }
    }
    // Deadlines: the machine sees time only as events.
    let now = host.now_ms();
    if host.state().phase.deadline_ms().is_some_and(|deadline| now >= deadline) {
        changed |= drive(host, Event::DeadlinePassed { now_ms: now });
    } else if host.state().phase.recheck_due(now) {
        changed |= drive(host, Event::RecheckDue { now_ms: now });
    }
    // A dead isolated process is a supervisor disconnect (or a failed launch).
    #[cfg(not(target_arch = "wasm32"))]
    if host.state().child.is_some() && host.state().phase.is_live() {
        let exited = host.state_mut().child.as_mut().and_then(|c| c.try_wait().ok()).flatten().is_some();
        if exited {
            let launching = matches!(host.state().phase, State::Launching { .. });
            changed |= drive(host, if launching { Event::SpawnFailed { now_ms: now } } else { Event::SupervisorDisconnected { now_ms: now } });
        }
    }
    // Once the state is not live (or the machine is empty), the isolated process must go.
    #[cfg(not(target_arch = "wasm32"))]
    if host.state().child.is_some()
        && (!host.state().phase.is_live() || matches!(host.state().phase, State::Purging { .. }))
        && let Some(mut child) = host.state_mut().child.take()
    {
        child.kill().ok();
    }
    // Worker completions land as events.
    while let Ok(outcome) = host.state().outcomes.1.try_recv() {
        let now = host.now_ms();
        let event = match outcome {
            Outcome::SpawnReady { session_id, identity_ok } => {
                if identity_ok {
                    Event::ServerReady { session_id, now_ms: now }
                } else {
                    Event::IdentityMismatch { now_ms: now }
                }
            }
            Outcome::SpawnFailed => Event::SpawnFailed { now_ms: now },
            Outcome::HookProof { verified } => {
                if verified {
                    Event::HookVerified { now_ms: now }
                } else {
                    Event::HookMissing { now_ms: now }
                }
            }
            Outcome::Purged { failed } => Event::Purged { failed, now_ms: now },
        };
        changed |= drive(host, event);
    }
    changed
}

/// Performs one effect. True when the window should redraw.
fn run_effect(host: &mut dyn MatterSupervisorHost, effect: Effect) -> bool {
    match effect {
        Effect::Spawn(plan) => spawn_isolated(host, *plan),
        Effect::ProbeHook { server_url, challenge: _ } => probe_hook(host, server_url),
        Effect::Purge { root } => purge_tree(host, root),
        Effect::Blocked(reason) => {
            host.toast_fail(t!("rune.matterSupervisor.blocked.title").to_owned(), format!("{} ({})", t!("rune.matterSupervisor.blocked.description"), reason.label()));
            true
        }
    }
}

/// Creates the per-matter tree (purging any crashed run's leftovers first), then spawns the
/// isolated server inside it and starts the readiness worker. Unsupported and unresolvable
/// environments fail closed through [`Outcome::SpawnFailed`].
#[cfg(not(target_arch = "wasm32"))]
fn spawn_isolated(host: &mut dyn MatterSupervisorHost, plan: LaunchPlan) -> bool {
    host.state_mut().child = None;
    // A crashed run's leftovers for this matter go first; the purge guard keeps this scoped.
    isolation::purge(&plan.layout.root).ok();
    let spawned = isolation::create(&plan.layout).ok().and_then(|()| host.resolve_cli()).and_then(|argv| {
        let (program, base_args) = argv.split_first()?;
        let mut cmd = std::process::Command::new(program);
        cmd.args(base_args);
        cmd.args(["serve", "--hostname", "127.0.0.1", "--port", &isolation::PROTECTED_SERVER_PORT.to_string()]);
        cmd.env_clear().envs(&plan.env);
        // The one deliberate inheritance (the probe's `env -i PATH="$PATH"` line): the CLI
        // needs PATH to run tools. No other host variable passes; the sentinel
        // (`isolation::HOST_ENV_SENTINEL`) is absent from the allowlist by construction.
        if let Some(path) = std::env::var_os("PATH") {
            cmd.env("PATH", path);
        }
        cmd.current_dir(&plan.layout.mirror);
        cmd.stdin(std::process::Stdio::null()).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null());
        cmd.spawn().ok()
    });
    match spawned {
        Some(child) => {
            host.state_mut().child = Some(child);
            start_readiness_worker(host, plan);
            true
        }
        None => {
            send_outcome(host, Outcome::SpawnFailed);
            true
        }
    }
}

/// Web and other unsupported platforms get no spawn at all: the machine fails closed.
#[cfg(target_arch = "wasm32")]
fn spawn_isolated(host: &mut dyn MatterSupervisorHost, _plan: LaunchPlan) -> bool {
    send_outcome(host, Outcome::SpawnFailed);
    true
}

/// Starts the worker that waits for the isolated server's loopback port and reports the launch
/// marker's plumbing check with it.
#[cfg(not(target_arch = "wasm32"))]
fn start_readiness_worker(host: &mut dyn MatterSupervisorHost, plan: LaunchPlan) {
    let sender = host.state().outcomes.0.clone();
    let wake = host.waker();
    let identity = plan.identity.clone();
    drop(rune::task::spawn("matter-supervisor-ready", move || {
        let port_open = wait_for_port(150);
        let outcome = if port_open {
            Outcome::SpawnReady {
                session_id: format!("synthetic-{:x}", identity.nonce),
                identity_ok: identity.verify(),
            }
        } else {
            Outcome::SpawnFailed
        };
        sender.send(outcome).ok();
        if let Some(wake) = wake {
            wake();
        }
    }));
}

/// Re-probes the hook through the gated route: the dev-only attestation plus a live isolated
/// server. Without the attestation this fails closed, which is the honest state of the
/// prototype (no gate is wired into the app yet).
#[cfg(not(target_arch = "wasm32"))]
fn probe_hook(host: &mut dyn MatterSupervisorHost, _server_url: String) -> bool {
    let sender = host.state().outcomes.0.clone();
    let wake = host.waker();
    // The dev-only acknowledgment is process configuration read at this effect's boundary:
    // this feature crate has no app config.rs layer to route it through
    // (`features/updater/src/feed.rs::env` reads process env the same way).
    #[allow(clippy::disallowed_methods)]
    let acknowledged = std::env::var(HOOK_PROOF_ACK_ENV).ok().as_deref() == Some(HOOK_PROOF_ACK);
    drop(rune::task::spawn("matter-supervisor-hook", move || {
        // The proof's liveness half: the isolated server is still answering. The attestation
        // half is the operator's `HOOK_PROOF_ACK_ENV`; both are required.
        let live = wait_for_port(5);
        sender.send(Outcome::HookProof { verified: acknowledged && live }).ok();
        if let Some(wake) = wake {
            wake();
        }
    }));
    true
}

/// Web builds never hold a hook proof: fail closed.
#[cfg(target_arch = "wasm32")]
fn probe_hook(host: &mut dyn MatterSupervisorHost, _server_url: String) -> bool {
    send_outcome(host, Outcome::HookProof { verified: false });
    true
}

/// Kills nothing here (the poll reaps the process once the state is not live) and starts the
/// worker that removes the per-matter tree.
#[cfg(not(target_arch = "wasm32"))]
fn purge_tree(host: &mut dyn MatterSupervisorHost, root: PathBuf) -> bool {
    let sender = host.state().outcomes.0.clone();
    let wake = host.waker();
    drop(rune::task::spawn("matter-supervisor-purge", move || {
        let failed = isolation::purge(&root).is_err();
        sender.send(Outcome::Purged { failed }).ok();
        if let Some(wake) = wake {
            wake();
        }
    }));
    true
}

#[cfg(target_arch = "wasm32")]
fn purge_tree(host: &mut dyn MatterSupervisorHost, _root: PathBuf) -> bool {
    send_outcome(host, Outcome::Purged { failed: false });
    true
}

/// Delivers a worker outcome through the state's channel so the next poll sees it as an event.
fn send_outcome(host: &mut dyn MatterSupervisorHost, outcome: Outcome) {
    host.state().outcomes.0.send(outcome).ok();
}

/// Waits up to `tries` × 100 ms for the isolated server's loopback port. A listener check, not
/// a protocol trace: the probe harness's HTTP handshake trace covers the protocol level.
#[cfg(not(target_arch = "wasm32"))]
fn wait_for_port(tries: usize) -> bool {
    for _ in 0..tries {
        if std::net::TcpStream::connect(("127.0.0.1", isolation::PROTECTED_SERVER_PORT)).is_ok() {
            return true;
        }
        std::thread::sleep(std::time::Duration::from_millis(100));
    }
    false
}

/// Best-effort synchronous purge on window close: only when the state holds a plan and the
/// machine is not already purging. A failure here leaves the tree for the next launch's
/// recreate (and the journal records the close).
pub fn close_purge(host: &mut dyn MatterSupervisorHost) {
    #[cfg(not(target_arch = "wasm32"))]
    {
        let root = match &host.state().phase {
            State::Invalidated { plan, .. } | State::Launching { plan, .. } | State::AwaitingHookProof { plan, .. } | State::Protected { plan, .. } => Some(plan.purge_root()),
            _ => None,
        };
        if let Some(root) = root {
            if let Some(mut child) = host.state_mut().child.take() {
                child.kill().ok();
            }
            isolation::purge(&root).ok();
        }
    }
    #[cfg(target_arch = "wasm32")]
    {
        let _ = host;
    }
}

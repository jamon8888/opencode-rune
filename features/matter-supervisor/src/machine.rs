//! The protected-session supervisor machine (`AGENTS.md` "Explicit state machines"): one
//! [`State`] whose variants carry only the data valid in that state, one [`step`] transition
//! function returning [`Effect`]s for the host to perform, timers and async completions arriving
//! as [`Event`]s.
//!
//! This is the PS-3 synthetic-only prototype of the matter supervisor's lifecycle
//! (`docs/privacy-shield/implementation-specs.md`, "PS-3"): Idle → Launching (isolated server
//! over a synthetic matter mirror) → AwaitingHookProof → Protected, with every failure —
//! Hacienda readiness, stale projection, sandbox failure, unsupported type, supervisor
//! disconnect, hook proof missing, server-key change — landing in fail-closed
//! [`State::Invalidated`]. It models the boundary; it does not establish protected mode, and it
//! never holds matter content: everything here is synthetic ids and paths.

use std::collections::BTreeMap;
use std::path::PathBuf;

use crate::identity::{self, Identity};
use crate::isolation;

/// How long the isolated server has to answer before the launch fails closed.
pub const LAUNCH_TIMEOUT_MS: i64 = 20_000;
/// How long the hook proof has to arrive once the isolated server is up.
pub const HOOK_PROOF_TIMEOUT_MS: i64 = 10_000;
/// Each hook re-verification gets this long to answer before the state fails closed.
pub const RECHECK_TIMEOUT_MS: i64 = 10_000;
/// A `Protected` state re-probes its hook this long before its recheck deadline.
pub const RECHECK_MARGIN_MS: i64 = 5_000;

/// Why the machine went fail-closed. The label is content-free: it never carries matter or
/// session content, only the class of check that failed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reason {
    /// The Hacienda readiness check did not answer.
    HaciendaUnready,
    /// The matter's pseudonymized projection is stale or invalid.
    StaleProjection,
    /// The isolated spawn or its sandbox setup failed.
    Sandbox,
    /// A document type the mirror cannot represent safely.
    UnsupportedType,
    /// The privacy hook proof is missing, delayed, failed, disabled, or replaced.
    HookProof,
    /// The supervisor lost its isolated server or CLI process.
    SupervisorDisconnect,
    /// The active `ServerKey` moved away from the launch key.
    ServerChanged,
    /// The supervisor identity did not pass the start or recheck authentication.
    IdentityMismatch,
    /// A launch, hook-proof, or recheck deadline passed.
    Deadline,
    /// Purging the per-matter tree failed; the state stays fail-closed either way.
    Purge,
}

impl Reason {
    /// The content-free label surfaced to the person and the journal.
    pub fn label(self) -> &'static str {
        match self {
            Reason::HaciendaUnready => "hacienda-unready",
            Reason::StaleProjection => "stale-projection",
            Reason::Sandbox => "sandbox-failed",
            Reason::UnsupportedType => "unsupported-type",
            Reason::HookProof => "hook-proof-missing",
            Reason::SupervisorDisconnect => "supervisor-disconnected",
            Reason::ServerChanged => "server-key-changed",
            Reason::IdentityMismatch => "identity-mismatch",
            Reason::Deadline => "deadline-passed",
            Reason::Purge => "purge-failed",
        }
    }
}

/// One protected session's launch record: everything later states need to recheck identity,
/// purge the per-matter tree, and show what the isolated process was given.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LaunchPlan {
    /// The synthetic matter this session is bound to (a fabricated id, never a real matter).
    pub matter_id: String,
    /// The `ServerKey` the window was on at launch; the recheck compares against it.
    pub server_key: String,
    /// The synthetic supervisor identity sealed for this launch.
    pub identity: Identity,
    /// The isolated loopback server the session is pinned to (routing, not proof).
    pub server_url: String,
    /// The per-matter protected tree: fresh HOME/XDG, mirror, and session logs.
    pub layout: isolation::Layout,
    /// The env allowlist the isolated process gets; no other host variable passes.
    pub env: BTreeMap<String, String>,
}

impl LaunchPlan {
    /// The only directory a purge of this session may remove.
    pub fn purge_root(&self) -> PathBuf {
        self.layout.root.clone()
    }
}

/// Where the machine is. Every variant carries only what is valid while the machine is there:
/// `Idle` and `Closed` carry nothing, live states carry the plan, and only live-protected states
/// carry a session id.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub enum State {
    /// No protected session. Ordinary Rune sessions are unaffected and visibly unprotected.
    #[default]
    Idle,
    /// Spawning the isolated server and its synthetic mirror; nothing may be submitted.
    Launching { plan: LaunchPlan, deadline_ms: i64 },
    /// The isolated server answered; waiting for the privacy-hook proof before any submission.
    AwaitingHookProof { plan: LaunchPlan, session_id: String, deadline_ms: i64 },
    /// Every check is live: identity verified, hook proof held, server key unchanged.
    Protected { plan: LaunchPlan, session_id: String, recheck_deadline_ms: i64 },
    /// Fail-closed. No provider submission. The plan is kept only to purge its tree on close.
    Invalidated { plan: LaunchPlan, reason: Reason },
    /// Close or cancel in progress: the per-matter tree purge effect is out.
    Purging { plan: LaunchPlan },
    /// Purged. Terminal for this machine; a new launch starts fresh.
    Closed,
}

impl State {
    /// The state's name, for the journal and content-free surfaces.
    pub fn name(&self) -> &'static str {
        match self {
            State::Idle => "idle",
            State::Launching { .. } => "launching",
            State::AwaitingHookProof { .. } => "awaiting-hook-proof",
            State::Protected { .. } => "protected",
            State::Invalidated { reason, .. } => match reason {
                Reason::HaciendaUnready => "invalidated:hacienda-unready",
                Reason::StaleProjection => "invalidated:stale-projection",
                Reason::Sandbox => "invalidated:sandbox-failed",
                Reason::UnsupportedType => "invalidated:unsupported-type",
                Reason::HookProof => "invalidated:hook-proof-missing",
                Reason::SupervisorDisconnect => "invalidated:supervisor-disconnected",
                Reason::ServerChanged => "invalidated:server-key-changed",
                Reason::IdentityMismatch => "invalidated:identity-mismatch",
                Reason::Deadline => "invalidated:deadline-passed",
                Reason::Purge => "invalidated:purge-failed",
            },
            State::Purging { .. } => "purging",
            State::Closed => "closed",
        }
    }

    /// Whether a protected session exists in any form (live, failed, or being purged).
    pub fn is_live(&self) -> bool {
        !matches!(self, State::Idle | State::Closed)
    }

    /// Whether provider submission may leave the app right now. Only a fully protected state
    /// allows it; every other state fails closed.
    pub fn submission_allowed(&self) -> bool {
        matches!(self, State::Protected { .. })
    }

    /// The content-free reason submission is blocked, if it is.
    pub fn block_reason(&self) -> Option<&'static str> {
        match self {
            State::Protected { .. } => None,
            State::Idle => Some("no-protected-session"),
            State::Closed => Some("protected-session-closed"),
            State::Launching { .. } => Some("launch-incomplete"),
            State::AwaitingHookProof { .. } => Some("hook-unproven"),
            State::Invalidated { reason, .. } => Some(reason.label()),
            State::Purging { .. } => Some("purging"),
        }
    }

    /// The `ServerKey` the session launched on, while a plan exists.
    pub fn server_key(&self) -> Option<&str> {
        match self {
            State::Launching { plan, .. }
            | State::AwaitingHookProof { plan, .. }
            | State::Protected { plan, .. }
            | State::Invalidated { plan, .. }
            | State::Purging { plan } => Some(&plan.server_key),
            State::Idle | State::Closed => None,
        }
    }

    /// The wall-clock deadline the host must enforce with a [`Event::DeadlinePassed`], if any.
    pub fn deadline_ms(&self) -> Option<i64> {
        match self {
            State::Launching { deadline_ms, .. } | State::AwaitingHookProof { deadline_ms, .. } => Some(*deadline_ms),
            State::Protected { recheck_deadline_ms, .. } => Some(*recheck_deadline_ms),
            _ => None,
        }
    }

    /// Whether the host should re-probe the hook now (`Protected` only, inside the margin).
    pub fn recheck_due(&self, now_ms: i64) -> bool {
        match self {
            State::Protected { recheck_deadline_ms, .. } => now_ms >= recheck_deadline_ms - RECHECK_MARGIN_MS,
            _ => false,
        }
    }

    /// The launch plan, while one exists.
    pub fn plan(&self) -> Option<&LaunchPlan> {
        match self {
            State::Launching { plan, .. }
            | State::AwaitingHookProof { plan, .. }
            | State::Protected { plan, .. }
            | State::Invalidated { plan, .. }
            | State::Purging { plan } => Some(plan),
            State::Idle | State::Closed => None,
        }
    }

    fn invalidated(plan: LaunchPlan, reason: Reason) -> State {
        State::Invalidated { plan, reason }
    }
}

/// What happened. Async completions and timers arrive as events; the machine never performs I/O.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Event {
    /// Ask for a fresh protected session over a synthetic matter mirror.
    Launch { matter_id: String, protected_root: PathBuf, server_key: String, now_ms: i64 },
    /// The isolated server answered and the identity marker verified.
    ServerReady { session_id: String, now_ms: i64 },
    /// The isolated spawn failed, exited, or never came up.
    SpawnFailed { now_ms: i64 },
    /// The gated route proved the privacy hook is active.
    HookVerified { now_ms: i64 },
    /// The hook proof is missing, delayed, failed, disabled, or replaced.
    HookMissing { now_ms: i64 },
    /// The Hacienda readiness check did not answer.
    HaciendaUnready { now_ms: i64 },
    /// The matter's pseudonymized projection is stale or invalid.
    StaleProjection { now_ms: i64 },
    /// A document type the mirror cannot represent safely.
    UnsupportedType { now_ms: i64 },
    /// The supervisor lost its isolated server or CLI process.
    SupervisorDisconnected { now_ms: i64 },
    /// The active `ServerKey` changed; protected state clears before any submission.
    ServerChanged { now_ms: i64 },
    /// The supervisor identity did not pass the start or recheck authentication.
    IdentityMismatch { now_ms: i64 },
    /// A launch, hook-proof, or recheck deadline passed.
    DeadlinePassed { now_ms: i64 },
    /// The periodic hook re-verification is due (`Protected` only).
    RecheckDue { now_ms: i64 },
    /// Close or cancel: purge the per-matter tree.
    Close { now_ms: i64 },
    /// The purge effect completed; `failed` keeps the state fail-closed.
    Purged { failed: bool, now_ms: i64 },
}

impl Event {
    /// The event's name, for the journal.
    pub fn name(&self) -> &'static str {
        match self {
            Event::Launch { .. } => "launch",
            Event::ServerReady { .. } => "server-ready",
            Event::SpawnFailed { .. } => "spawn-failed",
            Event::HookVerified { .. } => "hook-verified",
            Event::HookMissing { .. } => "hook-missing",
            Event::HaciendaUnready { .. } => "hacienda-unready",
            Event::StaleProjection { .. } => "stale-projection",
            Event::UnsupportedType { .. } => "unsupported-type",
            Event::SupervisorDisconnected { .. } => "supervisor-disconnected",
            Event::ServerChanged { .. } => "server-changed",
            Event::IdentityMismatch { .. } => "identity-mismatch",
            Event::DeadlinePassed { .. } => "deadline-passed",
            Event::RecheckDue { .. } => "recheck-due",
            Event::Close { .. } => "close",
            Event::Purged { .. } => "purged",
        }
    }
}

/// What the host should do. Effects are returned for the caller to run, never performed here.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Effect {
    /// Spawn the isolated server under the plan's allowlist over the synthetic mirror.
    /// Boxed so the small probe/purge/blocked variants do not carry the plan's size.
    Spawn(Box<LaunchPlan>),
    /// Re-prove the privacy hook through the gated route before any submission.
    ProbeHook { server_url: String, challenge: String },
    /// Remove the per-matter protected tree.
    Purge { root: PathBuf },
    /// Tell the person, content-free, that provider submission is blocked.
    Blocked(Reason),
}

/// One recorded transition. Names and a timestamp only — never matter content.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Transition {
    pub from: &'static str,
    pub event: &'static str,
    pub to: &'static str,
    pub at_ms: i64,
}

/// The journal of recent transitions, hard-capped at [`JOURNAL_CAP`] entries (oldest dropped),
/// so the supervisor's own diagnostics stay bounded.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Journal {
    entries: std::collections::VecDeque<Transition>,
}

/// The journal's entry ceiling.
pub const JOURNAL_CAP: usize = 8;

impl Journal {
    /// Records one transition, dropping the oldest past the cap.
    pub fn record(&mut self, transition: Transition) {
        while self.entries.len() >= JOURNAL_CAP {
            self.entries.pop_front();
        }
        self.entries.push_back(transition);
    }

    /// The recent transitions, oldest first.
    pub fn entries(&self) -> impl Iterator<Item = &Transition> {
        self.entries.iter()
    }

    /// Whether anything has been recorded since the last clear.
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Clears the journal (a fresh launch's history is gone with its machine).
    pub fn clear(&mut self) {
        self.entries.clear();
        self.entries.shrink_to_fit();
    }
}

/// Advances [`State`] by one [`Event`], returning the [`Effect`]s for the host to perform.
///
/// The machine never performs I/O and never sees matter content: launches carry a synthetic
/// matter id and the protected root, and every failure lands in fail-closed
/// [`State::Invalidated`], from which only a purge ([`Event::Close`]) can proceed.
pub fn step(phase: &mut State, event: Event) -> Vec<Effect> {
    let now = match &event {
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
    };
    // One transition function, matching the whole machine by value; the caller puts `next` back.
    let (next, effects) = transition(std::mem::take(phase), event, now);
    *phase = next;
    effects
}

/// The transition table: `(state, event) -> (next state, effects)`, at wall-clock `now`.
fn transition(state: State, event: Event, now: i64) -> (State, Vec<Effect>) {
    match (state, event) {
        // A launch only starts from an empty machine; one protected session at a time.
        (State::Idle | State::Closed, Event::Launch { matter_id, protected_root, server_key, .. }) => {
            let layout = isolation::layout(&protected_root, &matter_id);
            let server_url = isolation::server_url();
            let identity = identity::Identity::seal(&matter_id, &server_key, now);
            let env = isolation::env_allowlist(&layout, &server_url);
            let plan = LaunchPlan { matter_id, server_key, identity, server_url, layout, env };
            let next = State::Launching { deadline_ms: now + LAUNCH_TIMEOUT_MS, plan: plan.clone() };
            (next, vec![Effect::Spawn(Box::new(plan))])
        }
        (State::Launching { plan, .. }, Event::ServerReady { session_id, .. }) => {
            let challenge = plan.identity.marker.clone();
            let next = State::AwaitingHookProof { deadline_ms: now + HOOK_PROOF_TIMEOUT_MS, plan: plan.clone(), session_id };
            let effect = Effect::ProbeHook { server_url: plan.server_url, challenge };
            (next, vec![effect])
        }
        (State::AwaitingHookProof { plan, session_id, .. }, Event::HookVerified { .. }) => {
            let next = State::Protected { plan, session_id, recheck_deadline_ms: now + RECHECK_TIMEOUT_MS };
            (next, Vec::new())
        }
        // A recheck restarts only its own window; the proof itself must still arrive as
        // `HookVerified` before the new deadline, or the state fails closed.
        (State::Protected { plan, session_id, .. }, Event::RecheckDue { .. }) => {
            let challenge = plan.identity.marker.clone();
            let server_url = plan.server_url.clone();
            let next = State::Protected { plan, session_id, recheck_deadline_ms: now + RECHECK_TIMEOUT_MS };
            (next, vec![Effect::ProbeHook { server_url, challenge }])
        }
        (State::Protected { plan, session_id, .. }, Event::HookVerified { .. }) => {
            let next = State::Protected { plan, session_id, recheck_deadline_ms: now + RECHECK_TIMEOUT_MS };
            (next, Vec::new())
        }
        // An already-purging machine ignores further closes (the purge effect is out).
        (State::Purging { plan }, Event::Close { .. }) => (State::Purging { plan }, Vec::new()),
        // Close or cancel from any other live state: purge, then closed.
        (state, Event::Close { .. }) if state.is_live() => {
            let Some(plan) = state.plan().cloned() else { return (state, Vec::new()) };
            let root = plan.purge_root();
            (State::Purging { plan }, vec![Effect::Purge { root }])
        }
        (State::Purging { .. }, Event::Purged { failed: false, .. }) => (State::Closed, Vec::new()),
        (State::Purging { plan }, Event::Purged { failed: true, .. }) => {
            (State::invalidated(plan, Reason::Purge), vec![Effect::Blocked(Reason::Purge)])
        }
        // Every failure, from any live state, lands fail-closed before anything is submitted.
        // A purging machine only listens to its purge result: a stray failure must not
        // interrupt the close it is already performing.
        (state, event) if state.is_live() && !matches!(state, State::Purging { .. }) => {
            let Some(plan) = state.plan().cloned() else { return (state, Vec::new()) };
            let reason = match event {
                Event::SpawnFailed { .. } => Reason::Sandbox,
                Event::HookMissing { .. } => Reason::HookProof,
                Event::HaciendaUnready { .. } => Reason::HaciendaUnready,
                Event::StaleProjection { .. } => Reason::StaleProjection,
                Event::UnsupportedType { .. } => Reason::UnsupportedType,
                Event::SupervisorDisconnected { .. } => Reason::SupervisorDisconnect,
                Event::ServerChanged { .. } => Reason::ServerChanged,
                Event::IdentityMismatch { .. } => Reason::IdentityMismatch,
                Event::DeadlinePassed { .. } => Reason::Deadline,
                _ => return (state, Vec::new()),
            };
            (State::invalidated(plan, reason), vec![Effect::Blocked(reason)])
        }
        // Idle, Closed, and out-of-order events do nothing.
        (state, _) => (state, Vec::new()),
    }
}

//! `Prototypes/Matter supervisor`: the PS-3 synthetic-only supervisor's state machine on a
//! stage. Triggers drive the machine directly — launch, server ready, hook proof, and every
//! failure — and effects are shown in the journal, never executed: the story spawns nothing and
//! touches nothing on disk. The real (native) effect execution lives in the desktop adapter
//! (`apps/desktop/src/surfaces/matter_supervisor.rs`) and runs only from its commands.

use std::path::PathBuf;

use opencode_i18n::t;
use opencode_feature_matter_supervisor as supervisor;
use rune::{El, Play, col, row, text};

use crate::App;
use crate::palette::Pal;
use crate::stories::{Story, Trigger, replay};

/// The synthetic protected root the story's launch shows: a placeholder name, never a real
/// path, because story effects are displayed rather than executed.
const SYNTHETIC_ROOT: &str = "synthetic-protected-root";

const KEYS: &[Trigger] = &[
    replay(open),
    Trigger { key: 'l', label: "Launch (synthetic matter)", run: launch },
    Trigger { key: 'v', label: "Isolated server ready", run: server_ready },
    Trigger { key: 'h', label: "Hook proof verified -> Protected", run: hook_verified },
    Trigger { key: 'm', label: "Hook proof missing (fail-closed)", run: hook_missing },
    Trigger { key: 'w', label: "ServerKey changed (switcher seam)", run: server_changed },
    Trigger { key: 'd', label: "Deadline passed", run: deadline },
    Trigger { key: 'f', label: "Spawn failed (sandbox)", run: spawn_failed },
    Trigger { key: 'q', label: "Hacienda unready", run: hacienda_unready },
    Trigger { key: 'p', label: "Stale projection", run: stale_projection },
    Trigger { key: 'y', label: "Unsupported type", run: unsupported_type },
    Trigger { key: 'g', label: "Supervisor disconnected", run: disconnected },
    Trigger { key: 'i', label: "Identity mismatch", run: identity_mismatch },
    Trigger { key: 'c', label: "Close (purge)", run: close },
    Trigger { key: 'e', label: "Purge done -> Closed", run: purged },
];

/// Replay: a fresh machine on the stage; the story's history starts empty.
fn reset(s: &mut App) {
    *s.kernel.slots.get_mut(&crate::surfaces::matter_supervisor::MATTER_SUPERVISOR) = supervisor::MatterSupervisorState::default();
    crate::stories::stage(s, view);
}

fn open(s: &mut App, _: &mut Play<App>) {
    reset(s);
}

/// Steps the machine directly and drops the effects (the story never spawns, probes, or purges).
fn step(s: &mut App, event: supervisor::Event) {
    let state = s.kernel.slots.get_mut(&crate::surfaces::matter_supervisor::MATTER_SUPERVISOR);
    let _ = supervisor::apply(state, event);
}

fn launch(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::Launch {
        matter_id: supervisor::SYNTHETIC_MATTER_ID.to_owned(),
        protected_root: PathBuf::from(SYNTHETIC_ROOT),
        server_key: crate::servers::runtime::desired(s).as_str().to_owned(),
        now_ms: *s.now_ms,
    });
}

fn server_ready(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::ServerReady { session_id: "synthetic-session".into(), now_ms: *s.now_ms });
}

fn hook_verified(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::HookVerified { now_ms: *s.now_ms });
}

fn hook_missing(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::HookMissing { now_ms: *s.now_ms });
}

fn server_changed(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::ServerChanged { now_ms: *s.now_ms });
}

fn deadline(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::DeadlinePassed { now_ms: *s.now_ms });
}

fn spawn_failed(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::SpawnFailed { now_ms: *s.now_ms });
}

fn hacienda_unready(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::HaciendaUnready { now_ms: *s.now_ms });
}

fn stale_projection(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::StaleProjection { now_ms: *s.now_ms });
}

fn unsupported_type(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::UnsupportedType { now_ms: *s.now_ms });
}

fn disconnected(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::SupervisorDisconnected { now_ms: *s.now_ms });
}

fn identity_mismatch(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::IdentityMismatch { now_ms: *s.now_ms });
}

fn close(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::Close { now_ms: *s.now_ms });
}

fn purged(s: &mut App, _: &mut Play<App>) {
    step(s, supervisor::Event::Purged { failed: false, now_ms: *s.now_ms });
}

fn fact(p: &Pal, label: &str, value: String) -> El {
    row().key(format!("fact-{label}")).gap(10.0).center_y()
        .child(text(label.to_owned()).font(crate::view::UI).color(p.muted).w(190.0))
        .child(text(value).font(crate::view::UI).color(p.text).shrink().min_w(0.0))
}

pub fn view(s: &App, p: &Pal) -> El {
    use crate::surfaces::matter_supervisor::MatterSupervisorHost as _;
    let state = s.state();
    let gate = match state.phase.block_reason() {
        None => t!("rune.matterSupervisor.story.allowed").to_owned(),
        Some(reason) => format!("{} ({reason})", t!("rune.matterSupervisor.story.blocked")),
    };
    let mut facts = col().key("supervisor-facts").gap(4.0).child(fact(p, t!("rune.matterSupervisor.story.state"), state.phase.name().to_owned()));
    facts = facts.child(fact(p, t!("rune.matterSupervisor.story.gate"), gate));
    if let Some(plan) = state.phase.plan() {
        facts = facts
            .child(fact(p, t!("rune.matterSupervisor.story.facts"), plan.identity.marker.clone()))
            .child(fact(p, "matter", plan.matter_id.clone()))
            .child(fact(p, "server key", plan.server_key.clone()))
            .child(fact(p, "server url", plan.server_url.clone()))
            .child(fact(p, "home", plan.layout.home.to_string_lossy().into_owned()))
            .child(fact(p, t!("rune.matterSupervisor.story.env"), format!("{} keys", plan.env.len())))
            .child(fact(p, t!("rune.matterSupervisor.story.sentinel"), t!("rune.matterSupervisor.story.sentinelAbsent").to_owned()));
    }
    let mut journal = col().key("supervisor-journal").gap(2.0);
    for entry in state.journal.entries() {
        journal = journal.child(fact(p, entry.from, format!("-- {} --> {}", entry.event, entry.to)));
    }
    if state.journal.is_empty() {
        journal = journal.child(text(t!("rune.matterSupervisor.story.empty").to_owned()).font(crate::view::UI).color(p.muted));
    }
    col().key("matter-supervisor-story").w_full().max_w(720.0).gap(14.0).px(16.0).py(16.0)
        .child(text(t!("rune.matterSupervisor.story.title").to_owned()).font(crate::view::UI).color(p.text))
        .child(facts)
        .child(text(t!("rune.matterSupervisor.story.journal").to_owned()).font(crate::view::UI).color(p.muted))
        .child(journal)
        .child(text(t!("rune.matterSupervisor.story.note").to_owned()).font(crate::view::UI).color(p.muted))
}

rune_register::register!(crate::stories::STORY_LIST: Story = [
    Story { path: "Prototypes/Matter supervisor", scene: reset, knobs: &[], keys: KEYS, variants: &[] },
]);

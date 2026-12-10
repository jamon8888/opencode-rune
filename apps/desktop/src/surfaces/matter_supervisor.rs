//! Desktop host adapter for `opencode-feature-matter-supervisor` (`features/matter-supervisor`):
//! the PS-3 synthetic-only supervisor prototype. The machine, identity, and isolation plumbing
//! live in the feature crate; this adapter only supplies the app's seams — the active
//! `ServerKey` (the Settings › Servers switcher's target), the protected root under the app's
//! data dir, the resolved CLI — and registers the poll, the close purge, and the launch/close
//! commands.

pub use opencode_feature_matter_supervisor::*;

use opencode_i18n::key;
use opencode_kernel::{CommandEntry, Feature, KernelBuilder, Slot};

use crate::App;

pub(crate) static MATTER_SUPERVISOR: Slot<MatterSupervisorState> = Slot::new();

impl MatterSupervisorHost for App {
    fn state(&self) -> &MatterSupervisorState {
        self.kernel.slots.get(&MATTER_SUPERVISOR)
    }

    fn state_mut(&mut self) -> &mut MatterSupervisorState {
        self.kernel.slots.get_mut(&MATTER_SUPERVISOR)
    }

    /// The server the window's page is on — exactly what the Settings › Servers switcher
    /// changes (`features/settings/src/pages/servers/switcher.rs::select` →
    /// `surface.selectServer`), so a change lands here on the next poll and clears protected
    /// state before any submission.
    fn active_server_key(&self) -> Option<String> {
        Some(crate::servers::runtime::desired(self).as_str().to_owned())
    }

    /// Per-matter protected trees live beside the app's own data, in their own namespace. On
    /// the web build (no app data dir) this is `None` and the feature fails closed.
    fn protected_root(&self) -> Option<std::path::PathBuf> {
        crate::dirs::data().map(|data| data.join("matter-supervisor"))
    }

    /// The OpenCode CLI command, resolved the same way the local sidecar resolves it
    /// (`apps/desktop/src/workspace/servers/sidecar/cli.rs::resolve_uncached`'s cached front).
    fn resolve_cli(&self) -> Option<Vec<String>> {
        crate::servers::sidecar::resolve_cli_command().0.filter(|c| !c.is_empty())
    }
}

/// Kernel feature registration for the matter supervisor prototype.
pub struct MatterSupervisorFeature;

impl Feature<App> for MatterSupervisorFeature {
    fn id(&self) -> &'static str {
        "feature.matter-supervisor"
    }

    fn register(&self, builder: &mut KernelBuilder<App>) {
        builder.register_slot(&MATTER_SUPERVISOR);
        // After ingest.servers, so a server-key switch lands as an invalidation in the same
        // frame it happens; the poll reads only its own slot and the derived server key.
        builder.schedule(crate::tick::stage::INGEST_LOCAL, "matter-supervisor.poll", |s, _, tx| poll(s, tx));
        // A window closing purges its protected session's tree best-effort; the next launch
        // recreates it fresh (crash recovery), which is the purge cycle's other half.
        builder.add_close("matter-supervisor.close", |s| close_purge(s));
        builder.add_command(
            CommandEntry::<App>::from_key(
                "privacy.matter-supervisor.launch",
                key!("rune.matterSupervisor.command.launch"),
                crate::commands::order::MATTER_SUPERVISOR_LAUNCH,
                |s, _tx| {
                    request_launch(s);
                },
            )
            .describe(key!("rune.matterSupervisor.command.launch.description")),
        );
        builder.add_command(
            CommandEntry::<App>::from_key(
                "privacy.matter-supervisor.close",
                key!("rune.matterSupervisor.command.close"),
                crate::commands::order::MATTER_SUPERVISOR_CLOSE,
                |s, _tx| {
                    request_close(s);
                },
            )
            .describe(key!("rune.matterSupervisor.command.close.description")),
        );
    }
}

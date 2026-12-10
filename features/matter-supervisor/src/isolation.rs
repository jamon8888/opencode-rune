//! Per-matter isolation plumbing: the protected tree a launched CLI lives in, and the env
//! allowlist it receives (`docs/privacy-shield/implementation-specs.md`, "PS-3").
//!
//! The layout mirrors the probe harness's synthetic supervisor tree
//! (`prototypes/privacy-egress-gate/run-ps3-linux-supervisor.sh`): a fresh `HOME` with one XDG
//! dir each for config, data, state, and cache, a read-only-intent synthetic mirror, and a
//! session log dir — all under one per-matter protected root, never the shared default home.
//! The allowlist mirrors the probe's `env -i` line: nothing passes unless it is listed here.
//!
//! The tree these functions compute is the purge scope too: [`purge`] removes it only when the
//! marker file [`create`] wrote is present, so a wrong path can never be wiped.

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

/// The isolated server's fixed loopback port. One protected session at a time per machine for
/// this prototype: the desktop sidecar keeps 4096 and its debug-isolated server 3084; this one
/// stays apart from both. Two simultaneous protected launches would collide on it and the
/// second fails closed.
pub const PROTECTED_SERVER_PORT: u16 = 4310;

/// The env sentinel the probe harness plants on the host
/// (`run-cli-hacienda-split.sh`: `HOST_ENV_CANARY=synthetic-host-env-canary`) to verify a
/// spawned CLI does not inherit host environment. Here the allowlist makes that structural:
/// [`env_allowlist`] simply has no entry for it.
pub const HOST_ENV_SENTINEL: (&str, &str) = ("HOST_ENV_CANARY", "synthetic-host-env-canary");

/// The synthetic API key the probe's config uses; never a real credential.
pub const SYNTHETIC_API_KEY: &str = "synthetic-key";

/// The marker file [`create`] writes at the protected root; [`purge`] refuses to remove a tree
/// without it.
const PURGE_MARKER: &str = ".matter-supervisor";

/// The per-matter protected tree.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Layout {
    /// The whole tree for this matter: the only directory a purge may remove.
    pub root: PathBuf,
    /// The fresh `HOME` the isolated process gets (never the shared default home).
    pub home: PathBuf,
    /// `XDG_CONFIG_HOME` under the protected home.
    pub config: PathBuf,
    /// `XDG_DATA_HOME` under the protected home: session databases live here.
    pub data: PathBuf,
    /// `XDG_STATE_HOME` under the protected home: CLI logs live here.
    pub state: PathBuf,
    /// `XDG_CACHE_HOME` under the protected home.
    pub cache: PathBuf,
    /// The synthetic matter mirror the CLI may read (writes here are the next boundary, not
    /// proven by this prototype).
    pub mirror: PathBuf,
    /// Where this session's CLI transcripts and logs collect, inside the protected root.
    pub logs: PathBuf,
}

/// The protected tree for `matter_id` under the host's protected root
/// (`<protected_root>/<matter_id>/…`).
pub fn layout(protected_root: &Path, matter_id: &str) -> Layout {
    let root = protected_root.join(matter_id);
    let home = root.join("home");
    Layout {
        mirror: root.join("mirror"),
        logs: root.join("session"),
        config: home.join("config"),
        data: home.join("data"),
        state: home.join("state"),
        cache: home.join("cache"),
        home,
        root,
    }
}

/// The isolated server's loopback URL: routing, not proof (`OPENCODE_SERVER_URL` selects a
/// server; it does not authenticate one).
pub fn server_url() -> String {
    format!("http://127.0.0.1:{PROTECTED_SERVER_PORT}")
}

/// The env allowlist the isolated process gets. The host may add `PATH` from its own
/// environment at spawn time (the CLI needs it to run tools; the probe passes `PATH` the same
/// way inside its `env -i` line) — no other host variable passes.
pub fn env_allowlist(tree: &Layout, server_url: &str) -> BTreeMap<String, String> {
    let mut env = BTreeMap::new();
    env.insert("HOME".into(), tree.home.to_string_lossy().into_owned());
    env.insert("XDG_CONFIG_HOME".into(), tree.config.to_string_lossy().into_owned());
    env.insert("XDG_DATA_HOME".into(), tree.data.to_string_lossy().into_owned());
    env.insert("XDG_STATE_HOME".into(), tree.state.to_string_lossy().into_owned());
    env.insert("XDG_CACHE_HOME".into(), tree.cache.to_string_lossy().into_owned());
    // The isolated server this session is pinned to. Routing, not proof: identity and
    // server-key rechecks live in `identity` and the machine's `ServerChanged` event.
    env.insert("OPENCODE_SERVER_URL".into(), server_url.to_owned());
    env.insert("OPENCODE_CONFIG".into(), tree.config.join("opencode.json").to_string_lossy().into_owned());
    // The documented deny flags the probe passes, so the CLI neither fetches a public catalog
    // (the network boundary denies it anyway) nor auto-updates inside the protected tree.
    env.insert("OPENCODE_DISABLE_MODELS_FETCH".into(), "true".into());
    env.insert("OPENCODE_DISABLE_AUTOUPDATE".into(), "true".into());
    env.insert("OPENCODE_CONFIG_PROJECT_DISABLE".into(), "1".into());
    env.insert("OPENAI_API_KEY".into(), SYNTHETIC_API_KEY.into());
    env
}

/// The synthetic mirror fixture the CLI may read: fabricated values only, matching the probe's
/// fixture, never matter data.
pub const MIRROR_FIXTURE: &str = "Jean Dupont, jean.dupont@example.test, +33 6 12 34 56 78\n";
pub const MIRROR_FIXTURE_NAME: &str = "fixture.txt";

/// The synthetic provider config the CLI gets. Its provider points at a loopback gate nothing
/// listens on in this prototype: provider submission is denied by absence, and the hook-proof
/// check still gates the state machine before any submission is attempted.
pub const SYNTHETIC_CONFIG: &str = r#"{"$schema":"https://opencode.ai/config.json","model":"probe/probe-model","providers":{"probe":{"name":"Synthetic Hacienda relay","env":["OPENAI_API_KEY"],"package":"@opencode/ai/providers/openai-compatible","settings":{"baseURL":"http://127.0.0.1:9/v1"},"models":{"probe-model":{"modelID":"probe-model","name":"Probe model","limit":{"context":8192,"output":1024},"capabilities":{"tools":false,"input":["text"],"output":["text"]}}}}}}"#;

/// Creates the protected tree, its marker, the synthetic mirror fixture, and the synthetic
/// provider config. Fails closed: the caller turns an error into a spawn failure.
#[cfg(not(target_arch = "wasm32"))]
pub fn create(tree: &Layout) -> std::io::Result<()> {
    for dir in [tree.root.as_path(), tree.home.as_path(), tree.config.as_path(), tree.data.as_path(), tree.state.as_path(), tree.cache.as_path(), tree.mirror.as_path(), tree.logs.as_path()] {
        std::fs::create_dir_all(dir)?;
    }
    std::fs::write(tree.root.join(PURGE_MARKER), tree.root.to_string_lossy().as_bytes())?;
    std::fs::write(tree.mirror.join(MIRROR_FIXTURE_NAME), MIRROR_FIXTURE)?;
    std::fs::write(tree.config.join("opencode.json"), SYNTHETIC_CONFIG)?;
    Ok(())
}

/// Removes the protected tree, but only when it carries [`PURGE_MARKER`] (written by
/// [`create`]): a wrong or foreign path is left untouched and reported.
#[cfg(not(target_arch = "wasm32"))]
pub fn purge(tree_root: &Path) -> std::io::Result<()> {
    if !tree_root.join(PURGE_MARKER).exists() {
        return Err(std::io::Error::new(std::io::ErrorKind::PermissionDenied, "protected tree marker absent"));
    }
    std::fs::remove_dir_all(tree_root)
}

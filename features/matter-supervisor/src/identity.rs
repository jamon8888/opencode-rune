//! The synthetic supervisor identity: the launch record sealed at session start and rechecked on
//! server changes (`docs/privacy-shield/implementation-specs.md`, "PS-3").
//!
//! This is launch plumbing, not authentication. Like the probe harness's temporary identity file
//! (`prototypes/privacy-egress-gate/run-ps3-linux-supervisor.sh`, `SUPERVISOR_IDENTITY`), the
//! marker here proves the launch record traveled intact between the supervisor's own steps — it
//! is not an authenticated production identity and not a trust boundary against a compromised
//! process. The digest is a keyed std hash over the record, computed and verified within one
//! app run (the std hasher is not stable across releases, which a per-run marker never needs).

use std::hash::{DefaultHasher, Hash, Hasher};

/// The synthetic key mixed into every digest. Shared with the app process only, like the
/// probe's synthetic HMAC key; it is not a production secret.
pub const SYNTHETIC_SECRET: &str = "synthetic-matter-supervisor-launch-secret";

/// The marker prefix, mirroring the probe's `ps3-synthetic-supervisor:<session>` identity.
pub const MARKER_PREFIX: &str = "ps3-synthetic-supervisor";

/// A sealed launch record: which synthetic matter, which `ServerKey`, when, with what nonce.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Identity {
    /// The synthetic matter the session is bound to (a fabricated id, never a real matter).
    pub matter_id: String,
    /// The `ServerKey` the window was on at launch; a change invalidates protected state.
    pub server_key: String,
    /// Wall-clock seal time, in milliseconds.
    pub issued_at_ms: i64,
    /// Distinguishes two launches of the same matter in the same millisecond.
    pub nonce: u64,
    /// The sealed marker (`ps3-synthetic-supervisor:<digest>`), recomputed and compared by
    /// [`Identity::verify`].
    pub marker: String,
}

/// The record's digest input, hashed with the synthetic key.
fn digest(matter_id: &str, server_key: &str, issued_at_ms: i64, nonce: u64) -> u64 {
    let mut hasher = DefaultHasher::new();
    SYNTHETIC_SECRET.hash(&mut hasher);
    matter_id.hash(&mut hasher);
    server_key.hash(&mut hasher);
    issued_at_ms.hash(&mut hasher);
    nonce.hash(&mut hasher);
    hasher.finish()
}

impl Identity {
    /// Seals a launch record for `matter_id` on `server_key`. The nonce derives from the record
    /// itself, which is enough to tell two synthetic launches apart; this is a marker, not a
    /// uniqueness guarantee.
    pub fn seal(matter_id: &str, server_key: &str, issued_at_ms: i64) -> Identity {
        let nonce = {
            let mut hasher = DefaultHasher::new();
            matter_id.hash(&mut hasher);
            issued_at_ms.hash(&mut hasher);
            hasher.finish()
        };
        let marker = format!("{MARKER_PREFIX}:{:016x}", digest(matter_id, server_key, issued_at_ms, nonce));
        Identity { matter_id: matter_id.to_owned(), server_key: server_key.to_owned(), issued_at_ms, nonce, marker }
    }

    /// Whether the marker still matches the record: the launch-plumbing check the host runs
    /// before it trusts the record again (session start, recheck on server changes).
    pub fn verify(&self) -> bool {
        let expected = format!("{MARKER_PREFIX}:{:016x}", digest(&self.matter_id, &self.server_key, self.issued_at_ms, self.nonce));
        expected == self.marker
    }
}

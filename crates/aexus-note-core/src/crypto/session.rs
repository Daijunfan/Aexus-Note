//! In-memory visibility changes for protected note projections.
//! Queued effects depend on SQL commit. Expiry and observed stale credentials
//! take effect immediately, including when the requesting operation later fails.
use std::collections::{BTreeSet, HashMap, HashSet};
use std::time::{Duration, Instant};

use serde_json::Value;

pub(super) struct UnlockedNote {
    pub(super) document: Value,
    pub(super) password: String,
    pub(super) digest: Vec<u8>,
    pub(super) accessed: Instant,
}

pub(super) enum SessionEffect {
    Unlock(String, UnlockedNote),
    Close(String),
    Plaintext(String),
    Clear,
    Master(String),
}

#[derive(Default)]
pub(crate) struct SessionState {
    pub(super) unlocked: HashMap<String, UnlockedNote>,
    pub(super) master_password: Option<String>,
    pub(super) master_accessed: Option<Instant>,
    pub(super) pending: Vec<SessionEffect>,
    revoked: BTreeSet<String>,
}

fn canonical_id(id: &str) -> String {
    uuid::Uuid::parse_str(id)
        .map(|uuid| uuid.hyphenated().to_string().to_ascii_uppercase())
        .unwrap_or_else(|_| id.to_owned())
}

impl SessionState {
    pub(crate) fn begin(&mut self, auto_lock_minutes: f64) -> bool {
        self.pending.clear();
        let before = self.unlocked.len();
        if auto_lock_minutes > 0.0 {
            let timeout = Duration::from_secs_f64((auto_lock_minutes * 60.0).min(31_536_000.0));
            self.unlocked.retain(|id, note| {
                let valid = note.accessed.elapsed() < timeout;
                if !valid { self.revoked.insert(canonical_id(id)); }
                valid
            });
            if self.master_accessed.is_some_and(|accessed| accessed.elapsed() >= timeout) {
                self.master_password = None;
                self.master_accessed = None;
            }
        }
        before != self.unlocked.len()
    }

    pub(crate) fn finish(&mut self, committed: bool) {
        if !committed {
            self.pending.clear();
            return;
        }
        for change in std::mem::take(&mut self.pending) {
            match change {
                SessionEffect::Unlock(id, note) => { self.unlocked.insert(id, note); }
                SessionEffect::Close(id) => self.revoke(&id),
                SessionEffect::Plaintext(id) => { self.unlocked.remove(&id); }
                SessionEffect::Clear => self.clear_readable_sessions(),
                SessionEffect::Master(password) => {
                    self.master_password = Some(password);
                    self.master_accessed = Some(Instant::now());
                }
            }
        }
    }

    pub(crate) fn unlocked_ids(&self) -> HashSet<String> {
        self.unlocked.keys().cloned().collect()
    }

    pub(crate) fn has_active_sessions(&self) -> bool {
        !self.unlocked.is_empty() || self.master_password.is_some()
    }

    pub(super) fn revoke(&mut self, id: &str) {
        let target = canonical_id(id);
        let mut removed = false;
        self.unlocked.retain(|existing, _| {
            if canonical_id(existing) == target {
                removed = true;
                false
            } else {
                true
            }
        });
        if removed {
            self.revoked.insert(target);
        }
    }

    pub(crate) fn queue_close(&mut self, id: String) {
        self.pending.push(SessionEffect::Close(id));
    }

    /// Called after permanent deletion commits. A missing cache entry never
    /// generates a new invalidation, even if the purge result repeats its ID.
    pub(crate) fn revoke_removed(&mut self, ids: &[String]) {
        if ids.is_empty() || self.unlocked.is_empty() { return; }
        let removed: HashSet<_> = ids.iter().map(|id| canonical_id(id)).collect();
        self.unlocked.retain(|id, _| {
            let key = canonical_id(id);
            if removed.contains(&key) {
                self.revoked.insert(key);
                false
            } else {
                true
            }
        });
    }

    fn clear_readable_sessions(&mut self) {
        self.revoked.extend(self.unlocked.drain().map(|(id, _)| canonical_id(&id)));
        self.master_password = None;
        self.master_accessed = None;
    }

    pub(crate) fn reset(&mut self) {
        self.clear_readable_sessions();
        self.pending.clear();
    }

    /// Passive one-shot delivery. This never validates a password, renews an
    /// inactivity deadline, or consumes uncommitted session effects.
    pub(crate) fn take_revoked_note_ids(&mut self) -> Vec<String> {
        std::mem::take(&mut self.revoked).into_iter().collect()
    }
}

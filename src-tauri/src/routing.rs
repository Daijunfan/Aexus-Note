use std::sync::{atomic::{AtomicU64, Ordering}, Arc, Mutex};

use serde_json::Value;

#[derive(Clone)]
pub(crate) struct Store(
    pub(crate) Arc<Mutex<aexus_note_core::AexusStore>>,
    Arc<AtomicU64>,
    Option<u64>,
);

#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub(crate) struct Projection {
    pub(crate) generation: u64,
    pub(crate) revision: u64,
}

pub(crate) struct Execution {
    pub(crate) result: Result<Value, String>,
    pub(crate) projection_changed: bool,
    pub(crate) published: Option<(u64, Projection)>,
    pub(crate) revoked_note_ids: Vec<String>,
}

impl Store {
    pub(crate) fn new(store: aexus_note_core::AexusStore) -> Self {
        Self(Arc::new(Mutex::new(store)), Arc::new(AtomicU64::new(0)), None)
    }

    /// Bind a request or background task to the selected store before any await.
    /// Cloning that request for OCR must retain the original generation.
    pub(crate) fn snapshot(&self) -> Self {
        Self(self.0.clone(), self.1.clone(), Some(self.2.unwrap_or_else(|| self.generation())))
    }

    pub(crate) fn generation(&self) -> u64 {
        self.1.load(Ordering::Acquire)
    }

    pub(crate) fn require_current(&self) -> Result<(), String> {
        if self.2.is_some_and(|generation| generation != self.generation()) {
            return Err("The active workspace changed. Reopen the item and try again.".to_owned());
        }
        Ok(())
    }

    /// Called while the core mutex is held, after a successful replacement.
    pub(crate) fn advance_generation(&self) {
        self.1.fetch_add(1, Ordering::AcqRel);
    }

    pub(crate) fn execute(&self, operation: &str, payload: Value) -> Execution {
        if aexus_note_canvas::is_pure_operation(operation) {
            return Execution {
                result: aexus_note_canvas::execute(operation, payload),
                projection_changed: false,
                published: None,
                revoked_note_ids: Vec::new(),
            };
        }
        if matches!(operation, "attachment.reindex" | "attachment.ocr.index") {
            // Native extraction deliberately releases the SQL mutex. Its individual
            // transactions may change projections even if a later extraction fails.
            let before = self.projection_revision();
            let result = if operation == "attachment.reindex" {
                crate::ocr_service::reindex(self, payload)
            } else {
                match payload["id"].as_str() {
                    Some(id) => crate::ocr_service::index(self, id),
                    None => Err("An attachment identifier is required for OCR.".to_owned()),
                }
            };
            let (after, revoked_note_ids) = self.0.lock().ok()
                .map(|mut store| (Some(store.projection_revision()), store.take_revoked_note_ids()))
                .unwrap_or_else(|| (None, Vec::new()));
            let projection_changed = before.zip(after).is_some_and(|(before, after)| before != after)
                || (result.is_ok() && aexus_note_core::operation_changes_projection(operation));
            return Execution { result, projection_changed, published: None, revoked_note_ids };
        }
        self.execute_core_observed(operation, payload, true)
    }

    pub(crate) fn execute_core(&self, operation: &str, payload: Value) -> Result<Value, String> {
        self.execute_core_observed(operation, payload, false).result
    }

    pub(crate) fn projection_revision(&self) -> Option<u64> {
        self.0.lock().ok().map(|store| store.projection_revision())
    }

    fn execute_core_observed(&self, operation: &str, payload: Value, drain_revocations: bool) -> Execution {
        let mut store = match self.0.lock() {
            Ok(store) => store,
            Err(_) => return Execution {
                result: Err("The workspace session is unavailable after a failed operation.".to_owned()),
                projection_changed: false,
                published: None,
                revoked_note_ids: Vec::new(),
            },
        };
        // Checking after taking the same mutex as activation closes the race
        // between queueing a worker and its eventual write to a reused ID.
        if let Err(error) = self.require_current() {
            return Execution { result: Err(error), projection_changed: false, published: None, revoked_note_ids: Vec::new() };
        }
        let before = store.projection_revision();
        let result = store.execute(operation, payload).map_err(|error| {
            if error.code() == "conflict" || !error.recovery_warnings().is_empty() {
                // Keep the original CAS or runtime code, message and any rollback
                // diagnostics inside the existing Result<Value, String> IPC.
                error.details().to_string()
            } else {
                error.to_string()
            }
        });
        if result.is_ok() && matches!(operation, "backup.restore" | "database.import") {
            self.advance_generation();
        }
        let revision = store.projection_revision();
        let revoked_note_ids = if drain_revocations { store.take_revoked_note_ids() } else { Vec::new() };
        let projection_changed = revision != before
            || (result.is_ok() && aexus_note_core::operation_changes_projection(operation));
        // Capture both numbers under the core lock. A separate session or external
        // change observed by execute advances the revision an additional time.
        let published = (result.is_ok()
            && before.checked_add(1) == Some(revision))
            .then(|| (before, Projection { generation: self.generation(), revision }));
        Execution { result, projection_changed, published, revoked_note_ids }
    }
}

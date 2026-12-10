use tauri::AppHandle;

use super::{apply_effects, audit_active, coordinator::{Action, CANCELLED}, is_workspace_window, update};

/// Holds other editors quiescent while the caller performs a durable core write.
///
/// Move this guard into the blocking worker itself. Keeping it only in the future
/// awaiting that worker could release editors if the awaiting future is cancelled.
/// Emit the resulting store/session invalidation before consuming `finish`.
#[must_use = "Keep the permit alive until the durable write and its notifications finish."]
pub(crate) struct WorkspaceWritePermit {
    app: AppHandle,
    id: Option<u64>,
}

impl WorkspaceWritePermit {
    pub(crate) fn finish(mut self) -> Result<(), String> {
        let Some(id) = self.id else { return Ok(()); };
        let effects = update(&self.app, |state| state.finish_external_write(id, true))?;
        self.id = None;
        apply_effects(&self.app, effects);
        Ok(())
    }
}

impl Drop for WorkspaceWritePermit {
    fn drop(&mut self) {
        let Some(id) = self.id.take() else { return; };
        match update(&self.app, |state| state.finish_external_write(id, false)) {
            Ok(effects) => apply_effects(&self.app, effects),
            Err(error) => eprintln!("Unable to release the workspace write barrier: {error}"),
        }
    }
}

async fn prepare(
    app: &AppHandle,
    caller_label: &str,
    action: Action,
) -> Result<WorkspaceWritePermit, String> {
    if !is_workspace_window(caller_label) {
        return Err("Only an editable workspace can coordinate a durable write.".to_owned());
    }
    if audit_active(app) {
        return Ok(WorkspaceWritePermit { app: app.clone(), id: None });
    }
    let mut preparation = update(app, |state| state.begin_external_write(caller_label, action))??;
    // Install the guard before the first await so abandoning preparation also
    // cancels the cohort and restores every frontend already waiting on it.
    let permit = WorkspaceWritePermit { app: app.clone(), id: Some(preparation.id) };
    apply_effects(app, std::mem::take(&mut preparation.effects));
    loop {
        preparation.receiver.recv().await
            .unwrap_or_else(|| Err(CANCELLED.to_owned()))?;
        if update(app, |state| state.claim_external_write(preparation.id))?? {
            return Ok(permit);
        }
    }
}

/// Flushes every other ready editor before restore/import replaces the store.
/// The caller must already be inside its own frontend write barrier.
pub(crate) async fn prepare_store_replacement(
    app: &AppHandle,
    caller_label: &str,
) -> Result<WorkspaceWritePermit, String> {
    prepare(app, caller_label, Action::Replace).await
}

/// Flushes every other ready editor before a caller-owned note.close operation.
/// This does not clear sessions itself; the permitted worker performs exactly the
/// requested all-note or single-note close and publishes its normal invalidation.
pub(crate) async fn prepare_session_close(
    app: &AppHandle,
    caller_label: &str,
) -> Result<WorkspaceWritePermit, String> {
    prepare(app, caller_label, Action::Lock).await
}

/// Flushes each editor before the settings window reads the workspace for export.
pub(crate) async fn prepare_workspace_snapshot(
    app: &AppHandle,
    caller_label: &str,
) -> Result<WorkspaceWritePermit, String> {
    prepare(app, caller_label, Action::Snapshot).await
}

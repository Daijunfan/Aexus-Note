//! Lifecycle maintenance for GUI-owned stores. File selection, opening a store,
//! import and WebView requests never invoke this worker.
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, Condvar, Mutex, TryLockError,
};
use std::time::Duration;

use tauri::{AppHandle, Manager};

use crate::{events, lifecycle, routing::Store};

const INTERVAL: Duration = Duration::from_secs(60 * 60);
const FIRST_RETRY: Duration = Duration::from_secs(1);
const MAX_RETRY: Duration = Duration::from_secs(60);
const OPERATION: &str = "trash.expire";

struct Expiration {
    count: u64,
    purged_note_ids: Option<Vec<String>>,
}

#[derive(Default)]
struct Worker {
    started: AtomicBool,
    stopped: Mutex<bool>,
    wake: Condvar,
}

#[derive(Clone, Default)]
pub(crate) struct RetentionState(Arc<Worker>);

impl RetentionState {
    pub(crate) fn stop(&self) {
        // The worker holds this guard during the core transaction only. Exit
        // waits for file/SQL commit or rollback, never for UI event delivery.
        if let Ok(mut stopped) = self.0.stopped.lock() {
            *stopped = true;
        }
        self.0.wake.notify_all();
    }

    fn wait(&self, delay: Duration) -> bool {
        let Ok(stopped) = self.0.stopped.lock() else { return false; };
        self.0.wake.wait_timeout_while(stopped, delay, |stopped| !*stopped)
            .is_ok_and(|(stopped, _)| !*stopped)
    }

    /// None defers a busy tick. The core alone owns the workspace identity,
    /// strict 30-day cutoff, deletion predicates and attachment transaction.
    fn expire(&self, app: &AppHandle, store: &Store) -> Result<Option<Expiration>, String> {
        if lifecycle::is_global_barrier_pending(app) {
            return Ok(None);
        }
        let mut core = match store.0.try_lock() {
            Ok(core) => core,
            Err(TryLockError::WouldBlock) => return Ok(None),
            Err(TryLockError::Poisoned(_)) => return Err("The workspace store is unavailable.".into()),
        };
        // Recheck with the same writer mutex that serializes workspace swaps.
        // A later replacement must wait for this transaction to finish.
        if lifecycle::is_global_barrier_pending(app) {
            return Ok(None);
        }
        let stopped = self.0.stopped.lock()
            .map_err(|_| "The retention worker is unavailable.".to_owned())?;
        if *stopped {
            return Ok(None);
        }
        let result = core.expire_deleted_notes().map_err(|error| error.to_string())?;
        let count = result["count"].as_u64()
            .ok_or_else(|| "The retention operation returned an invalid count.".to_owned())?;
        Ok(Some(Expiration { count, purged_note_ids: events::purged_note_ids(OPERATION, &result) }))
    }

    fn run(self, app: AppHandle, store: Store) {
        let mut delay = Duration::ZERO;
        let mut retry = FIRST_RETRY;
        while self.wait(delay) {
            match self.expire(&app, &store) {
                Ok(None) => {
                    // Startup readers may briefly hold the writer mutex. Back off
                    // only if nothing ran, never immediately retry a failed write.
                    delay = retry;
                    retry = (retry * 2).min(MAX_RETRY);
                    continue;
                }
                Ok(Some(Expiration { count: 0, .. })) => {}
                Ok(Some(expired)) => events::changed_with_purged(&app, OPERATION, None, expired.purged_note_ids),
                Err(error) => events::native_error(&app, OPERATION, None, &error),
            }
            delay = INTERVAL;
            retry = FIRST_RETRY;
        }
    }
}

/// Called once by managed GUI startup, after registering Store and RetentionState.
pub(crate) fn start(app: &AppHandle) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(app) {
        return Ok(());
    }
    let state = app.state::<RetentionState>().inner().clone();
    if state.0.started.swap(true, Ordering::AcqRel) {
        return Ok(());
    }
    let worker = state.clone();
    let store = app.state::<Store>().inner().clone();
    let handle = app.clone();
    match std::thread::Builder::new().name("aexus-trash-retention".to_owned())
        .spawn(move || worker.run(handle, store))
    {
        Ok(worker) => {
            drop(worker);
            Ok(())
        }
        Err(error) => {
            state.0.started.store(false, Ordering::Release);
            Err(format!("Cannot start trash retention: {error}"))
        }
    }
}

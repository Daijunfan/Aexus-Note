//! Global native activity clock and external/session projection observation.
use std::{
    sync::{atomic::{AtomicBool, Ordering}, Arc, Condvar, Mutex},
    time::{Duration, Instant},
};

use serde_json::{json, Value};
use tauri::{AppHandle, Manager, WebviewWindow};

use crate::{events, lifecycle, routing::{Projection, Store}};

const REFRESH_INTERVAL: Duration = Duration::from_secs(1);
const IDLE_CHECK_INTERVAL: Duration = Duration::from_secs(20);
const MAX_IDLE_SECONDS: f64 = 31_536_000.0;

struct Activity {
    last_input: Instant,
    last_requested: Option<Instant>,
    stopped: bool,
}

const MAX_PUBLISHED_INTERVALS: usize = 32;

#[derive(Default)]
struct PublishedRanges {
    generation: u64,
    intervals: Vec<(u64, u64)>,
}

struct MonitorState {
    activity: Mutex<Activity>,
    wake: Condvar,
    started: AtomicBool,
    published_ranges: Mutex<PublishedRanges>,
}

#[derive(Clone)]
pub(crate) struct SessionMonitor(Arc<MonitorState>);

impl Default for SessionMonitor {
    fn default() -> Self {
        Self(Arc::new(MonitorState {
            activity: Mutex::new(Activity {
                last_input: Instant::now(), last_requested: None, stopped: false,
            }),
            wake: Condvar::new(),
            started: AtomicBool::new(false),
            published_ranges: Mutex::new(PublishedRanges::default()),
        }))
    }
}

impl SessionMonitor {
    pub(crate) fn start(&self, app: &AppHandle) -> Result<(), String> {
        if self.0.started.swap(true, Ordering::AcqRel) { return Ok(()); }
        let monitor = self.clone();
        let handle = app.clone();
        match std::thread::Builder::new().name("aexus-session-monitor".to_owned())
            .spawn(move || monitor.run(handle))
        {
            Ok(worker) => { drop(worker); Ok(()) }
            Err(error) => {
                self.0.started.store(false, Ordering::Release);
                Err(format!("Cannot start workspace session monitoring: {error}"))
            }
        }
    }

    pub(crate) fn stop(&self) {
        if let Ok(mut activity) = self.0.activity.lock() { activity.stopped = true; }
        self.0.wake.notify_all();
    }

    fn record(&self) -> Result<(), String> {
        let mut activity = self.0.activity.lock()
            .map_err(|_| "The user activity clock is unavailable.".to_owned())?;
        activity.last_input = Instant::now();
        Ok(())
    }

    fn wait(&self) -> Result<bool, String> {
        let activity = self.0.activity.lock()
            .map_err(|_| "The user activity clock is unavailable.".to_owned())?;
        if activity.stopped { return Ok(false); }
        let (activity, _) = self.0.wake.wait_timeout(activity, REFRESH_INTERVAL)
            .map_err(|_| "The user activity clock is unavailable.".to_owned())?;
        Ok(!activity.stopped)
    }

    fn claim_idle(&self, minutes: f64) -> Result<bool, String> {
        if !minutes.is_finite() || minutes <= 0.0 { return Ok(false); }
        let timeout = Duration::from_secs_f64((minutes * 60.0).min(MAX_IDLE_SECONDS));
        let mut activity = self.0.activity.lock()
            .map_err(|_| "The user activity clock is unavailable.".to_owned())?;
        if activity.last_input.elapsed() < timeout
            || activity.last_requested == Some(activity.last_input)
        { return Ok(false); }
        // A failed flush is not retried automatically. New input permits a later idle attempt.
        activity.last_requested = Some(activity.last_input);
        Ok(true)
    }

    pub(crate) fn record_published(&self, before_revision: u64, projection: Projection) {
        if before_revision.checked_add(1) != Some(projection.revision) {
            return;
        }
        if let Ok(mut published) = self.0.published_ranges.lock() {
            if projection.generation < published.generation {
                return;
            }
            if projection.generation > published.generation {
                published.generation = projection.generation;
                published.intervals.clear();
            }
            published.intervals.push((before_revision, projection.revision));
            published.intervals.sort_unstable_by_key(|&(start, _)| start);
            let mut merged: Vec<(u64, u64)> = Vec::with_capacity(published.intervals.len());
            for (start, end) in published.intervals.drain(..) {
                match merged.last_mut() {
                    Some(last) if start <= last.1 => last.1 = last.1.max(end),
                    _ => merged.push((start, end)),
                }
            }
            if merged.len() > MAX_PUBLISHED_INTERVALS {
                let excess = merged.len() - MAX_PUBLISHED_INTERVALS;
                merged.drain(0..excess);
            }
            published.intervals = merged;
        }
    }

    fn already_published(&self, previous: Projection, current: Projection) -> bool {
        // A gap may contain revocations, changes from another process or a
        // failed broadcast. Only skip contiguous local revisions already delivered.
        previous.generation == current.generation
            && current.revision > previous.revision
            && self.0.published_ranges.lock().is_ok_and(|published| {
                published.generation == current.generation
                    && published.intervals.iter().any(|&(start, end)| {
                        start <= previous.revision && end >= current.revision
                    })
            })
    }

    fn run(&self, app: AppHandle) {
        let store = app.state::<Store>().inner().clone();
        let (mut previous, mut reload_signal) = store.0.lock().map(|core| {
            let projection = Projection { generation: store.generation(), revision: core.projection_revision() };
            (projection, core.gui_reload_signal().ok().flatten())
        }).unwrap_or_default();
        let mut next_idle_check = Instant::now() + IDLE_CHECK_INTERVAL;
        let mut last_error: Option<String> = None;
        loop {
            match self.wait() {
                Ok(true) => {}
                Ok(false) => return,
                Err(error) => { events::native_error(&app, "session.monitor", None, &error); return; }
            }
            let check_idle = Instant::now() >= next_idle_check;
            if check_idle { next_idle_check = Instant::now() + IDLE_CHECK_INTERVAL; }
            let result = poll(&store, check_idle).and_then(|Poll { projection: current, minutes, signal, revoked_note_ids }| {
                let reload_requested = signal.is_some() && signal != reload_signal;
                reload_signal = signal;
                let has_revocations = !revoked_note_ids.is_empty();
                if reload_requested || has_revocations || (current != previous && !self.already_published(previous, current)) {
                    events::emit_change_with_revocations(
                        &app,
                        if reload_requested { "gui.reload" } else { "session.refresh" },
                        None,
                        revoked_note_ids,
                    );
                }
                previous = current;
                let should_lock = match minutes {
                    Some(minutes) if !lifecycle::is_global_barrier_pending(&app) => self.claim_idle(minutes)?,
                    _ => false,
                };
                if should_lock { lifecycle::request_session_lock(&app)?; }
                Ok(())
            });
            match result {
                Ok(()) => last_error = None,
                Err(error) => {
                    // Poll failed before draining revocations; drain safely outside lock.
                    events::pending_revocations(&app);
                    if last_error.as_deref() != Some(error.as_str()) {
                        events::native_error(&app, "session.monitor", None, &error);
                    }
                    last_error = Some(error);
                }
            }
        }
    }
}

struct Poll {
    projection: Projection,
    minutes: Option<f64>,
    signal: Option<Vec<u8>>,
    revoked_note_ids: Vec<String>,
}

fn poll(store: &Store, check_idle: bool) -> Result<Poll, String> {
    let mut core = store.0.lock().map_err(|_| "The workspace session is unavailable.".to_owned())?;
    core.refresh_session_visibility().map_err(|error| error.to_string())?;
    let minutes = if check_idle && core.has_active_sessions() {
        let settings = core.execute("settings.get", json!({})).map_err(|error| error.to_string())?;
        Some(settings.get("autoLockMinutes").and_then(Value::as_f64).unwrap_or(5.0))
    } else { None };
    let signal = core.gui_reload_signal().map_err(|error| error.to_string())?;
    let projection = Projection { generation: store.generation(), revision: core.projection_revision() };
    let revoked_note_ids = core.take_revoked_note_ids();
    Ok(Poll { projection, minutes, signal, revoked_note_ids })
}

pub(crate) fn start(app: &AppHandle) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(app) { return Ok(()); }
    app.state::<SessionMonitor>().start(app)
}

pub(crate) fn record_activity(app: &AppHandle) -> Result<(), String> {
    #[cfg(debug_assertions)]
    if crate::audit::is_active(app) { return Ok(()); }
    app.state::<SessionMonitor>().record()?;
    lifecycle::cancel_session_lock_for_activity(app)
}

#[tauri::command]
pub(crate) fn record_user_activity(app: AppHandle, window: WebviewWindow) -> Result<(), String> {
    if !lifecycle::is_workspace_window(window.label()) {
        return Err("Only a workspace window can report user activity.".to_owned());
    }
    record_activity(&app)
}

#[cfg(test)]
mod tests {
    use super::{Projection, SessionMonitor};

    #[test]
    fn only_contiguous_published_local_saves_can_skip_a_refresh() {
        let monitor = SessionMonitor::default();
        let previous = Projection { generation: 4, revision: 8 };
        let saved = Projection { generation: 4, revision: 9 };
        let saved_second = Projection { generation: 4, revision: 10 };
        assert!(!monitor.already_published(previous, saved));
        monitor.record_published(previous.revision, saved);
        assert!(monitor.already_published(previous, saved));
        assert!(!monitor.already_published(Projection { revision: 7, ..previous }, saved));
        assert!(!monitor.already_published(Projection { generation: 3, ..previous }, saved));
        assert!(!monitor.already_published(saved, saved_second));
        monitor.record_published(saved.revision, saved_second);
        assert!(monitor.already_published(previous, saved_second));
        assert!(monitor.already_published(saved, saved_second));
        let replaced = Projection { generation: 5, ..previous };
        assert!(!monitor.already_published(replaced, Projection { generation: 5, ..saved }));
        // Out-of-order concurrent local broadcasts coalesce cleanly when contiguous.
        let r1 = Projection { generation: 6, revision: 1 };
        let r2 = Projection { generation: 6, revision: 2 };
        let r3 = Projection { generation: 6, revision: 3 };
        monitor.record_published(r2.revision, r3);
        assert!(!monitor.already_published(r1, r3));
        monitor.record_published(r1.revision, r2);
        assert!(monitor.already_published(r1, r3));
    }
}

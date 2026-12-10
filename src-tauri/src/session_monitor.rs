//! Global native activity clock and external/session projection observation.
use std::{
    sync::{atomic::{AtomicBool, Ordering}, Arc, Condvar, Mutex},
    time::{Duration, Instant},
};

use serde_json::{json, Value};
use tauri::{AppHandle, Manager, WebviewWindow};

use crate::{events, lifecycle, routing::Store};

const REFRESH_INTERVAL: Duration = Duration::from_secs(1);
const IDLE_CHECK_INTERVAL: Duration = Duration::from_secs(20);
const MAX_IDLE_SECONDS: f64 = 31_536_000.0;

struct Activity {
    last_input: Instant,
    last_requested: Option<Instant>,
    stopped: bool,
}

struct MonitorState {
    activity: Mutex<Activity>,
    wake: Condvar,
    started: AtomicBool,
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

    fn run(&self, app: AppHandle) {
        let store = app.state::<Store>().inner().clone();
        let mut revision = store.projection_revision().unwrap_or_default();
        let mut reload_signal = store.0.lock().ok().and_then(|core| core.gui_reload_signal().ok()).flatten();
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
            let result = poll(&store, check_idle).and_then(|Poll { revision: current, minutes, signal }| {
                let reload_requested = signal.is_some() && signal != reload_signal;
                reload_signal = signal;
                if reload_requested || current != revision {
                    revision = current;
                    events::changed(&app, if reload_requested { "gui.reload" } else { "session.refresh" }, None);
                }
                let should_lock = match minutes {
                    Some(minutes) if !lifecycle::is_global_barrier_pending(&app) => self.claim_idle(minutes)?,
                    _ => false,
                };
                if should_lock { lifecycle::request_session_lock(&app)?; }
                Ok(())
            });
            // Poll has released the SQL mutex, even when refresh/settings failed.
            // Direct native readers may also have revoked a session since the last tick.
            events::pending_revocations(&app);
            match result {
                Ok(()) => last_error = None,
                Err(error) => {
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
    revision: u64,
    minutes: Option<f64>,
    signal: Option<Vec<u8>>,
}

fn poll(store: &Store, check_idle: bool) -> Result<Poll, String> {
    let mut core = store.0.lock().map_err(|_| "The workspace session is unavailable.".to_owned())?;
    core.refresh_session_visibility().map_err(|error| error.to_string())?;
    let minutes = if check_idle {
        let settings = core.execute("settings.get", json!({})).map_err(|error| error.to_string())?;
        Some(settings.get("autoLockMinutes").and_then(Value::as_f64).unwrap_or(5.0))
    } else { None };
    let signal = core.gui_reload_signal().map_err(|error| error.to_string())?;
    Ok(Poll { revision: core.projection_revision(), minutes, signal })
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

mod coordinator;
mod external_write;

pub(crate) use external_write::{prepare_session_close, prepare_store_replacement, prepare_workspace_snapshot, WorkspaceWritePermit};

use std::sync::Mutex;

use serde_json::json;
use tauri::{AppHandle, Emitter, Manager, RunEvent, WebviewWindow, Window, WindowEvent};

use coordinator::{Action, Coordinator, Effects, Work, CANCELLED};

#[derive(Default)]
pub(crate) struct LifecycleState(Mutex<Coordinator>);

pub(crate) fn is_editor_window(label: &str) -> bool {
    label == "main" || label == "quick-note" || label.starts_with("note-")
}

pub(crate) fn is_workspace_window(label: &str) -> bool {
    is_editor_window(label) || label == crate::settings_window::LABEL
}

fn audit_active(app: &AppHandle) -> bool {
    #[cfg(debug_assertions)]
    {
        crate::audit::is_active(app)
    }
    #[cfg(not(debug_assertions))]
    {
        let _ = app;
        false
    }
}

fn update<T>(app: &AppHandle, operation: impl FnOnce(&mut Coordinator) -> T) -> Result<T, String> {
    let lifecycle = app.try_state::<LifecycleState>()
        .ok_or_else(|| "Close coordination is unavailable.".to_owned())?;
    let mut state = lifecycle.0.lock()
        .map_err(|_| "Close coordination is unavailable after a failed operation.".to_owned())?;
    Ok(operation(&mut state))
}

pub(crate) fn is_global_barrier_pending(app: &AppHandle) -> bool {
    update(app, |state| state.global_pending()).unwrap_or(true)
}

pub(crate) fn is_quit_pending(app: &AppHandle) -> bool {
    update(app, |state| state.quit_pending()).unwrap_or(true)
}

fn apply_effects(app: &AppHandle, effects: Effects) {
    // A menu task may be waiting for a quick-note ACK from a peer that must
    // itself flush before this cohort can proceed. Release that wait first.
    if is_global_barrier_pending(app) {
        if let Err(error) = crate::note_output::cancel_pending_quick_note_opens(
            app, "The workspace is closing, locking, or being replaced.",
        ) {
            crate::events::native_error(app, "quickNote.cancel", None, &error);
        }
    }
    // Tell an in-flight frontend its request was cancelled before waking its
    // acknowledged command, so it can suppress stale completion and errors.
    for notice in effects.cancelled {
        if let Err(error) = app.emit_to(
            notice.label.as_str(), "aexus://close-cancelled", notice.request,
        ) {
            eprintln!("Unable to deliver workspace cancellation: {error}");
        }
    }
    for (sender, result) in effects.replies {
        let _ = sender.try_send(result);
    }
    for notice in effects.notices {
        let pending = update(app, |state| state.notice_is_pending(&notice)).unwrap_or(false);
        if !pending {
            continue;
        }
        if let Err(error) = app.emit_to(
            notice.label.as_str(), "aexus://close-requested", notice.request.clone(),
        ) {
            eprintln!("Unable to request the workspace save barrier: {error}");
            match update(app, |state| {
                state.cancel(&notice.label, Some(&notice.request.request_id))
            }) {
                Ok(recovery) => apply_effects(app, recovery),
                Err(error) => eprintln!("Unable to cancel the undelivered save barrier: {error}"),
            }
        }
    }
    crate::menu::refresh_focused_context(app);
    if let Some(work) = effects.work {
        run_work(app, work);
    }
}

fn run_work(app: &AppHandle, work: Work) {
    match work {
        Work::Exit(id) => {
            if update(app, |state| state.prepare_exit(id)).unwrap_or(false) {
                app.state::<crate::speech::SpeechState>().cancel_all();
                app.state::<crate::ai::AiState>().cancel_all();
                app.exit(0);
            }
        }
        Work::Lock(id) => {
            let handle = app.clone();
            drop(tauri::async_runtime::spawn_blocking(move || {
                let action = match update(&handle, |state| state.lock_action(id)) {
                    Ok(action) => action,
                    Err(error) => {
                        eprintln!("Unable to coordinate session locking: {error}");
                        return;
                    }
                };
                let success = if action == Some(Action::Lock) {
                    handle.state::<crate::speech::SpeechState>().cancel_all();
                    handle.state::<crate::ai::AiState>().cancel_all();
                    let result = handle.try_state::<crate::routing::Store>()
                        .ok_or_else(|| "The workspace store is unavailable.".to_owned())
                        .and_then(|store| store.execute_core("note.close", json!({})));
                    match result {
                        Ok(_) => {
                            crate::events::changed(&handle, "note.close", None);
                            true
                        }
                        Err(error) => {
                            crate::events::native_error(&handle, "note.close", None, &error);
                            false
                        }
                    }
                } else {
                    // An upgrade to quit needs no extra session-clear operation.
                    action == Some(Action::Quit)
                };
                match update(&handle, |state| state.finish_lock(id, success)) {
                    Ok(effects) => apply_effects(&handle, effects),
                    Err(error) => eprintln!("Unable to finish session locking: {error}"),
                }
            }));
        }
    }
}

/// Starts one all-editor save barrier before the core clears unlocked sessions.
/// Returns after scheduling; success/failure is delivered through native events.
pub(crate) fn request_session_lock(app: &AppHandle) -> Result<(), String> {
    if audit_active(app) {
        return Ok(());
    }
    let effects = update(app, |state| state.begin_global(Action::Lock))?;
    apply_effects(app, effects);
    Ok(())
}

/// Fresh trusted activity cancels only a lock still collecting editor approvals.
pub(crate) fn cancel_session_lock_for_activity(app: &AppHandle) -> Result<(), String> {
    if audit_active(app) {
        return Ok(());
    }
    // Routine keyboard and wheel activity has no barrier to cancel. Check under
    // the same lock as cancellation so it never rebuilds the focused menu.
    let effects = update(app, |state| {
        state.global_pending().then(|| state.cancel_lock_for_activity())
    })?;
    if let Some(effects) = effects {
        apply_effects(app, effects);
    }
    Ok(())
}

fn require_editor(window: &WebviewWindow) -> Result<(), String> {
    if is_workspace_window(window.label()) {
        Ok(())
    } else {
        Err("This window is not an editable workspace.".to_owned())
    }
}

#[tauri::command]
pub(crate) fn frontend_ready(
    app: AppHandle,
    window: WebviewWindow,
    ready: bool,
) -> Result<bool, String> {
    require_editor(&window)?;
    if audit_active(&app) {
        return Ok(true);
    }
    let (accepted, effects) = update(&app, |state| state.set_ready(window.label(), ready))?;
    apply_effects(&app, effects);
    Ok(accepted)
}

#[tauri::command]
pub(crate) fn cancel_close(
    app: AppHandle,
    window: WebviewWindow,
    request_id: Option<String>,
) -> Result<(), String> {
    require_editor(&window)?;
    if audit_active(&app) {
        return Ok(());
    }
    let effects = update(&app, |state| state.cancel(window.label(), request_id.as_deref()))?;
    apply_effects(&app, effects);
    Ok(())
}

fn close_editor(window: &WebviewWindow) -> Result<(), String> {
    #[cfg(target_os = "macos")]
    if window.label() == "main" {
        // The main workspace stays mounted for Dock reopening.
        return window.hide().map_err(|error| error.to_string());
    }
    window.destroy().map_err(|error| error.to_string())
}

#[tauri::command]
pub(crate) async fn complete_close(
    app: AppHandle,
    window: WebviewWindow,
    quit: bool,
    request_id: Option<String>,
) -> Result<(), String> {
    require_editor(&window)?;
    if audit_active(&app) {
        return Err("Window close commands are disabled during native audit.".to_owned());
    }
    // Retain the old argument while deriving the action from trusted native state.
    let _ = quit;
    let mut approval = update(&app, |state| {
        state.approve(window.label(), request_id.as_deref())
    })??;
    apply_effects(&app, std::mem::take(&mut approval.effects));
    if approval.close_window {
        let result = close_editor(&window);
        if let Err(error) = &result {
            crate::events::native_error(&app, "window.close", Some(window.label()), error);
        }
        let effects = update(&app, |state| {
            state.window_closed(window.label(), &approval.request_id, result)
        })?;
        apply_effects(&app, effects);
    }
    // Votes stay pending until the whole cohort ends. Caller-owned writes release
    // them only after the actual core operation and its invalidation have finished.
    approval.receiver.recv().await.unwrap_or_else(|| Err(CANCELLED.to_owned()))
}

pub(crate) fn on_window_event(window: &Window, event: &WindowEvent) {
    let app = window.app_handle();
    if !is_workspace_window(window.label()) || audit_active(app) {
        return;
    }
    match event {
        WindowEvent::CloseRequested { api, .. } => {
            #[cfg(not(target_os = "macos"))]
            if window.label() == "main" {
                if !update(app, |state| state.exit_approved()).unwrap_or(false) {
                    api.prevent_close();
                    if !is_quit_pending(app) {
                        app.exit(0);
                    }
                    return;
                }
            }
            match update(app, |state| state.close_window(window.label())) {
                Ok(decision) => {
                    if decision.prevent {
                        api.prevent_close();
                    }
                    #[cfg(target_os = "macos")]
                    if !decision.prevent && window.label() == "main" {
                        api.prevent_close();
                        if let Err(error) = window.hide() {
                            eprintln!("Unable to hide the workspace: {error}");
                        }
                    }
                    apply_effects(app, decision.effects);
                }
                Err(error) => {
                    api.prevent_close();
                    eprintln!("Unable to close the workspace: {error}");
                }
            }
        }
        WindowEvent::Destroyed => {
            crate::note_output::on_window_destroyed(app, window.label());
            app.state::<crate::speech::SpeechState>().cancel_window(window.label());
            match update(app, |state| state.destroyed(window.label())) {
                Ok(effects) => apply_effects(app, effects),
                Err(error) => eprintln!("Unable to release workspace close state: {error}"),
            }
            crate::menu::forget_editor(app, window.label());
        }
        WindowEvent::ThemeChanged(theme) if crate::menu::current_theme(app).is_none() => {
            if let Some(webview) = app.get_webview_window(window.label()) {
                let color = crate::menu::window_background_color_for(None, Some(*theme));
                let _ = webview.set_background_color(Some(color));
            }
        }
        WindowEvent::Focused(_) => crate::menu::refresh_focused_context(app),
        _ => {}
    }
}

pub(crate) fn on_run_event(app: &AppHandle, event: RunEvent) {
    if audit_active(app) {
        // Audit exits must not wait for frontend votes or reactivate a window.
        return;
    }
    match event {
        RunEvent::ExitRequested { api, .. } => {
            match update(app, Coordinator::request_exit) {
                Ok(decision) => {
                    if decision.prevent {
                        api.prevent_exit();
                    } else {
                        app.state::<crate::speech::SpeechState>().cancel_all();
                        app.state::<crate::ai::AiState>().cancel_all();
                    }
                    apply_effects(app, decision.effects);
                }
                Err(error) => {
                    api.prevent_exit();
                    eprintln!("Unable to quit the workspace: {error}");
                }
            }
        }
        #[cfg(target_os = "macos")]
        RunEvent::Reopen { has_visible_windows: false, .. }
            if !is_global_barrier_pending(app) =>
        {
            if let Some(window) = app.get_webview_window("main") {
                let result = window.unminimize()
                    .and_then(|()| window.show())
                    .and_then(|()| window.set_focus());
                if let Err(error) = result {
                    eprintln!("Unable to reopen the workspace: {error}");
                }
            }
        }
        _ => {}
    }
}

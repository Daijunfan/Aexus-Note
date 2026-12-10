//! Acknowledged quick-note ownership is app state, not a property of the window.
//! No queue lock is held across Store access, window calls, or an await.
use std::{collections::VecDeque, sync::{Mutex, MutexGuard}};

use serde::Serialize;
use serde_json::{json, Value};
use tauri::{async_runtime::{channel, Receiver, Sender}, AppHandle, Emitter, Manager, WebviewWindow};

use crate::routing::Store;

type Completion = Result<(), String>;

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct QuickNoteOpen {
    request_id: String,
    id: String,
}

struct PendingOpen {
    request: QuickNoteOpen,
    completion: Sender<Completion>,
}

/// Captured before an open starts its asynchronous core read. A newly created
/// window may process a reuse request before its original builder returns.
#[derive(Clone, Copy, Default)]
pub(super) struct Opening {
    generation: u64,
    owner_revision: u64,
}

#[derive(Default)]
struct Requests {
    sequence: u64,
    opening: Opening,
    owner: Option<String>,
    local: Option<QuickNoteOpen>,
    pending: VecDeque<PendingOpen>,
}

impl Requests {
    fn check(&self, opening: Opening) -> Completion {
        if self.opening.generation != opening.generation {
            return Err("The quick-note window or workspace changed during opening.".to_owned());
        }
        Ok(())
    }

    fn next(&mut self, id: String) -> QuickNoteOpen {
        self.sequence = self.sequence.wrapping_add(1).max(1);
        QuickNoteOpen { request_id: format!("quick-open-{}", self.sequence), id }
    }

    fn publish(&mut self, id: String) {
        self.opening.owner_revision = self.opening.owner_revision.wrapping_add(1);
        self.owner = Some(id);
    }

    fn remove_external(&mut self, request_id: &str) -> Option<PendingOpen> {
        let index = self.pending.iter().position(|entry| entry.request.request_id == request_id)?;
        self.pending.remove(index)
    }

    fn target(&self, request_id: &str) -> Result<String, String> {
        self.local.iter().chain(self.pending.iter().map(|entry| &entry.request))
            .find(|request| request.request_id == request_id)
            .map(|request| request.id.clone())
            .ok_or_else(stale_request)
    }

    fn finish(&mut self, request_id: &str, result: &Completion) -> Result<Option<Sender<Completion>>, String> {
        let (request, completion) = if self.local.as_ref().is_some_and(|local| local.request_id == request_id) {
            (self.local.take().ok_or_else(stale_request)?, None)
        } else {
            let entry = self.remove_external(request_id).ok_or_else(stale_request)?;
            (entry.request, Some(entry.completion))
        };
        if result.is_ok() {
            self.publish(request.id);
        }
        Ok(completion)
    }
}

#[derive(Default)]
pub(crate) struct QuickNoteWindowState(Mutex<Requests>);

fn queue(app: &AppHandle) -> Result<MutexGuard<'_, Requests>, String> {
    app.try_state::<QuickNoteWindowState>()
        .ok_or_else(|| "The quick-note request queue has not been initialized.".to_owned())?
        .inner().0.lock().map_err(|_| "The quick-note request queue is unavailable.".to_owned())
}

fn stale_request() -> String {
    "This quick-note owner change is no longer pending.".to_owned()
}

fn require_quick_note(window: &WebviewWindow) -> Completion {
    if window.label() == "quick-note" {
        Ok(())
    } else {
        Err("Only the quick-note editor can acknowledge owner changes.".to_owned())
    }
}

pub(super) fn begin(app: &AppHandle) -> Result<Opening, String> {
    Ok(queue(app)?.opening)
}

pub(super) fn ensure_current(app: &AppHandle, opening: Opening) -> Completion {
    queue(app)?.check(opening)
}

pub(super) fn created(app: &AppHandle, opening: Opening, id: String) -> Completion {
    let mut requests = queue(app)?;
    requests.check(opening)?;
    // Never let a late builder overwrite an owner already adopted by the UI.
    if requests.opening.owner_revision == opening.owner_revision {
        requests.publish(id);
    }
    Ok(())
}

pub(super) fn local_open(app: &AppHandle, opening: Opening, id: String) -> Result<String, String> {
    let mut requests = queue(app)?;
    requests.check(opening)?;
    let request = requests.next(id);
    let ticket = request.request_id.clone();
    // A local switch cannot wait for its own write barrier. Only its explicit
    // post-adopt ACK can publish; superseded local tickets are no longer valid.
    requests.local = Some(request);
    Ok(ticket)
}

pub(super) fn is_eligible(note: &Value) -> bool {
    note["isQuickNote"].as_bool() == Some(true)
        && note["isDeleted"].as_bool() == Some(false)
        && note["isLocked"].as_bool() == Some(false)
        && note["isRedacted"].as_bool() != Some(true)
        && note["isLockedRedacted"].as_bool() != Some(true)
}

async fn still_eligible(app: &AppHandle, id: String) -> Result<bool, String> {
    let store = app.state::<Store>().inner().clone();
    tauri::async_runtime::spawn_blocking(move || {
        // Summary filtering avoids hydrating or unlocking any note. Purged IDs
        // produce no match, while real Store failures propagate to the caller.
        let rows = store.execute_core("note.list", json!({"isQuickNote": true, "isLocked": false}))?;
        let notes = rows.as_array().ok_or_else(|| "Invalid quick-note metadata.".to_owned())?;
        Ok(notes.iter().any(|note| is_eligible(note)
            && note["id"].as_str().is_some_and(|value| value.eq_ignore_ascii_case(&id))))
    }).await.map_err(|error| format!("Could not validate the quick-note owner: {error}"))?
}

pub(super) async fn current_owner(app: &AppHandle) -> Result<Option<String>, String> {
    loop {
        let (opening, owner) = {
            let requests = queue(app)?;
            (requests.opening, requests.owner.clone())
        };
        let Some(id) = owner else { return Ok(None); };
        let valid = still_eligible(app, id).await?;
        let mut requests = queue(app)?;
        if requests.opening.generation != opening.generation
            || requests.opening.owner_revision != opening.owner_revision
        {
            continue;
        }
        if !valid {
            requests.owner = None;
        }
        return Ok(requests.owner.clone());
    }
}

struct PendingGuard {
    app: AppHandle,
    request_id: String,
}

impl Drop for PendingGuard {
    fn drop(&mut self) {
        match queue(&self.app) {
            Ok(mut requests) => { let _ = requests.remove_external(&self.request_id); }
            Err(error) => eprintln!("Unable to release the quick-note request: {error}"),
        }
    }
}

fn enqueue(app: &AppHandle, opening: Opening, id: String) -> Result<(QuickNoteOpen, Receiver<Completion>), String> {
    let mut requests = queue(app)?;
    requests.check(opening)?;
    let request = requests.next(id);
    let (completion, receiver) = channel(1);
    requests.pending.push_back(PendingOpen { request: request.clone(), completion });
    Ok((request, receiver))
}

pub(super) async fn request_open(
    app: &AppHandle,
    window: &WebviewWindow,
    opening: Opening,
    id: String,
) -> Completion {
    super::windows::available(app)?;
    let (request, mut receiver) = enqueue(app, opening, id)?;
    let _guard = PendingGuard { app: app.clone(), request_id: request.request_id.clone() };
    // A global cohort may have started between the first check and insertion.
    super::windows::available(app)?;
    // Retain the request until ACK even if no JS listener is installed yet.
    app.emit_to(window.label(), "aexus://quick-note-open", request)
        .map_err(|error| format!("Cannot request the quick-note owner change: {error}"))?;
    receiver.recv().await
        .ok_or_else(|| "The quick-note owner change was cancelled.".to_owned())?
}

pub(super) fn pending_opens(
    app: &AppHandle,
    window: &WebviewWindow,
) -> Result<Vec<QuickNoteOpen>, String> {
    require_quick_note(window)?;
    Ok(queue(app)?.pending.iter().map(|entry| entry.request.clone()).collect())
}

pub(super) async fn complete_open(
    app: &AppHandle,
    window: &WebviewWindow,
    request_id: &str,
    error: Option<String>,
) -> Completion {
    require_quick_note(window)?;
    let id = queue(app)?.target(request_id)?;
    let reported_failure = error.is_some();
    let result = match error {
        Some(error) => Err(if error.trim().is_empty() {
            "The quick-note editor could not switch notes.".to_owned()
        } else { error }),
        None => still_eligible(app, id).await.and_then(|valid| {
            if valid { Ok(()) } else { Err("The selected quick note is no longer available.".to_owned()) }
        }),
    };
    // Recheck the ticket after the worker read: cancellation, teardown and
    // replacement may all have invalidated it. Publish and remove atomically.
    let completion = queue(app)?.finish(request_id, &result)?;
    if let Some(completion) = completion {
        completion.try_send(result.clone())
            .map_err(|_| "The quick-note owner change is no longer awaiting acknowledgement.".to_owned())?;
    }
    if reported_failure { Ok(()) } else { result }
}

fn invalidate(app: &AppHandle, reason: &str, invalidate_scene: bool, clear_owner: bool) -> Completion {
    let pending = {
        let mut requests = queue(app)?;
        if invalidate_scene {
            requests.opening.generation = requests.opening.generation.wrapping_add(1);
            requests.local = None;
        }
        if clear_owner {
            requests.owner = None;
        }
        std::mem::take(&mut requests.pending)
    };
    for entry in pending {
        let _ = entry.completion.try_send(Err(reason.to_owned()));
    }
    Ok(())
}

pub(super) fn cancel_pending(app: &AppHandle, reason: &str) -> Completion {
    // The local action holds no cross-window wait; allow it to finish inside
    // the quick-note editor's own barrier before that editor flushes globally.
    invalidate(app, reason, false, false)
}

pub(super) fn reset_owner(app: &AppHandle) -> Completion {
    invalidate(app, "The quick-note workspace has been replaced.", true, true)
}

pub(super) fn window_destroyed(app: &AppHandle, label: &str) {
    if label != "quick-note" {
        return;
    }
    // AppState.quickNoteId outlives the native scene.
    if let Err(error) = invalidate(app, "The quick-note window was closed.", true, false) {
        eprintln!("Unable to cancel closed quick-note requests: {error}");
    }
}

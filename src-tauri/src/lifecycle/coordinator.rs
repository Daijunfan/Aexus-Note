mod external_write;

use std::collections::{BTreeMap, BTreeSet};

use serde::Serialize;
use tauri::async_runtime::{channel, Receiver, Sender};

pub(super) const CANCELLED: &str = "Workspace close cancelled.";
type Completion = Result<(), String>;

#[derive(Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub(super) enum Action {
    Close,
    Quit,
    Lock,
    Replace,
    Snapshot,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(super) struct CloseRequest {
    pub request_id: String,
    pub quit: bool,
    pub action: Action,
}

pub(super) struct Notice {
    pub label: String,
    pub request: CloseRequest,
}

#[derive(Clone, Copy)]
pub(super) enum Work {
    Exit(u64),
    Lock(u64),
}

#[derive(Default)]
pub(super) struct Effects {
    pub notices: Vec<Notice>,
    pub cancelled: Vec<Notice>,
    pub replies: Vec<(Sender<Completion>, Completion)>,
    pub work: Option<Work>,
}

impl Effects {
    fn append(&mut self, mut other: Self) {
        self.notices.append(&mut other.notices);
        self.cancelled.append(&mut other.cancelled);
        self.replies.append(&mut other.replies);
        self.work = other.work.or(self.work);
    }
}

pub(super) struct Decision {
    pub prevent: bool,
    pub effects: Effects,
}

pub(super) struct Approval {
    pub receiver: Receiver<Completion>,
    pub request_id: String,
    pub close_window: bool,
    pub effects: Effects,
}

pub(super) struct Preparation {
    pub id: u64,
    pub receiver: Receiver<Completion>,
    pub effects: Effects,
}

struct PendingClose {
    request: CloseRequest,
    cohort: Option<u64>,
    close_window: bool,
    completion: Option<Sender<Completion>>,
}

#[derive(Default)]
struct Editor {
    ready: bool,
    pending: Option<PendingClose>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Stage {
    Collecting,
    Prepared,
    ExternalWrite,
    Locking,
    Exiting,
}

struct ExternalWrite {
    caller: String,
    preparation: Option<Sender<Completion>>,
    quit_requested: bool,
    deferred_closes: BTreeSet<String>,
}

struct Cohort {
    id: u64,
    action: Action,
    participants: BTreeSet<String>,
    stage: Stage,
    cancelled: bool,
    external: Option<ExternalWrite>,
}

#[derive(Default)]
pub(super) struct Coordinator {
    editors: BTreeMap<String, Editor>,
    cohort: Option<Cohort>,
    sequence: u64,
    exit_approved: bool,
    requested_exit: Option<u64>,
}

impl Coordinator {
    fn next_id(&mut self) -> u64 {
        self.sequence = self.sequence.wrapping_add(1).max(1);
        self.sequence
    }

    pub fn global_pending(&self) -> bool {
        self.cohort.is_some()
    }

    pub fn quit_pending(&self) -> bool {
        self.cohort.as_ref().is_some_and(|cohort| {
            cohort.action == Action::Quit
                || cohort.external.as_ref().is_some_and(|external| external.quit_requested)
        })
    }

    #[cfg(not(target_os = "macos"))]
    pub fn exit_approved(&self) -> bool {
        self.exit_approved
    }

    fn make_pending(&mut self, label: &str, action: Action, cohort: Option<u64>) -> Notice {
        let request = CloseRequest {
            request_id: format!("close-{}", self.next_id()),
            quit: action == Action::Quit,
            action,
        };
        self.editors.entry(label.to_owned()).or_default().pending = Some(PendingClose {
            request: request.clone(),
            cohort,
            close_window: action == Action::Close,
            completion: None,
        });
        Notice { label: label.to_owned(), request }
    }

    fn join_cohort(&mut self, label: &str, effects: &mut Effects) {
        let Some(cohort) = &mut self.cohort else { return; };
        if cohort.external.as_ref().is_some_and(|external| external.caller == label) {
            // The caller is already inside its own frontend write barrier.
            return;
        }
        let id = cohort.id;
        let action = cohort.action;
        if cohort.participants.insert(label.to_owned())
            && matches!(cohort.stage, Stage::Prepared | Stage::Exiting)
        {
            // Recheck readiness before an external permit or queued exit is accepted.
            cohort.stage = Stage::Collecting;
            self.exit_approved = false;
        }
        if let Some(pending) = self.editors.get_mut(label).and_then(|editor| editor.pending.as_mut()) {
            pending.cohort = Some(id);
            pending.request.action = action;
            pending.request.quit = action == Action::Quit;
        } else {
            effects.notices.push(self.make_pending(label, action, Some(id)));
        }
    }

    pub fn set_ready(&mut self, label: &str, ready: bool) -> (bool, Effects) {
        let previously_ready = self.editors.get(label).is_some_and(|editor| editor.ready);
        if ready && !previously_ready && self.cohort.as_ref().is_some_and(|cohort| {
            matches!(cohort.stage, Stage::ExternalWrite | Stage::Locking)
        }) {
            // Keep the frontend's listeners and readiness inert lease alive while
            // an already-authorized worker commits; it must reload before retrying.
            return (false, Effects::default());
        }
        self.editors.entry(label.to_owned()).or_default().ready = ready;
        if !ready && self.cohort.as_ref().is_some_and(|cohort| {
            cohort.stage != Stage::ExternalWrite
                && cohort.external.as_ref().is_some_and(|external| external.caller == label)
        }) {
            return (true, self.abort_global());
        }
        let mut effects = Effects::default();
        if ready {
            if self.cohort.is_some() {
                self.join_cohort(label, &mut effects);
            }
        } else if self.editors.get(label).and_then(|editor| editor.pending.as_ref()).is_some() {
            effects = self.cancel(label, None);
        }
        (true, effects)
    }

    pub fn close_window(&mut self, label: &str) -> Decision {
        let ready = self.editors.get(label).is_some_and(|editor| editor.ready);
        if self.exit_approved || !ready {
            return Decision { prevent: false, effects: Effects::default() };
        }
        let already_closing = self.editors.get(label).and_then(|editor| editor.pending.as_ref())
            .is_some_and(|pending| pending.close_window);
        if let Some(external) = self.cohort.as_mut().and_then(|cohort| cohort.external.as_mut()) {
            if !already_closing {
                external.deferred_closes.insert(label.to_owned());
            }
            return Decision { prevent: true, effects: Effects::default() };
        }
        let mut effects = Effects::default();
        if self.cohort.is_some() {
            self.join_cohort(label, &mut effects);
        } else if self.editors.get(label).and_then(|editor| editor.pending.as_ref()).is_none() {
            effects.notices.push(self.make_pending(label, Action::Close, None));
        }
        Decision { prevent: true, effects }
    }

    fn all_approved(&self) -> bool {
        self.cohort.as_ref().is_some_and(|cohort| {
            cohort.participants.iter().all(|label| {
                self.editors.get(label).and_then(|editor| editor.pending.as_ref())
                    .is_some_and(|pending| pending.cohort == Some(cohort.id) && pending.completion.is_some())
            })
        })
    }

    fn advance(&mut self, effects: &mut Effects) {
        if !self.all_approved() {
            return;
        }
        let Some(cohort) = &mut self.cohort else { return; };
        if cohort.stage != Stage::Collecting || cohort.cancelled {
            return;
        }
        if let Some(external) = &cohort.external {
            cohort.stage = Stage::Prepared;
            if let Some(sender) = &external.preparation {
                effects.replies.push((sender.clone(), Ok(())));
            }
        } else if cohort.action == Action::Quit {
            cohort.stage = Stage::Exiting;
            self.exit_approved = true;
            effects.work = Some(Work::Exit(cohort.id));
        } else if cohort.action == Action::Lock {
            cohort.stage = Stage::Locking;
            effects.work = Some(Work::Lock(cohort.id));
        }
    }

    pub fn begin_global(&mut self, action: Action) -> Effects {
        let mut effects = Effects::default();
        if let Some(cohort) = &mut self.cohort {
            if let Some(external) = &mut cohort.external {
                if action == Action::Quit {
                    external.quit_requested = true;
                }
                // Neither idle locking nor quitting may overtake a host-owned write.
                return effects;
            }
            if action == Action::Quit {
                cohort.action = Action::Quit;
            }
        } else {
            let id = self.next_id();
            self.cohort = Some(Cohort {
                id,
                action,
                participants: BTreeSet::new(),
                stage: Stage::Collecting,
                cancelled: false,
                external: None,
            });
        }
        let labels = self.editors.iter().filter(|(_, editor)| editor.ready)
            .map(|(label, _)| label.clone()).collect::<Vec<_>>();
        for label in labels {
            self.join_cohort(&label, &mut effects);
        }
        self.advance(&mut effects);
        effects
    }

    pub fn request_exit(&mut self) -> Decision {
        if let Some(id) = self.requested_exit.take() {
            let approved = self.exit_approved
                && self.cohort.as_ref().is_some_and(|cohort| cohort.id == id);
            if approved {
                return Decision { prevent: false, effects: Effects::default() };
            }
            if self.cohort.as_ref().is_none_or(|cohort| cohort.id != id) {
                // This was an internal exit queued before its cohort was cancelled.
                return Decision { prevent: true, effects: Effects::default() };
            }
        }
        if self.exit_approved {
            return Decision { prevent: false, effects: Effects::default() };
        }
        let mut effects = self.begin_global(Action::Quit);
        let prevent = !self.exit_approved;
        if !prevent {
            // The current native ExitRequested event can perform the approved exit.
            effects.work = None;
        }
        Decision { prevent, effects }
    }

    pub fn prepare_exit(&mut self, id: u64) -> bool {
        if self.exit_approved && self.cohort.as_ref()
            .is_some_and(|cohort| cohort.id == id && cohort.stage == Stage::Exiting)
        {
            self.requested_exit = Some(id);
            true
        } else {
            false
        }
    }

    pub fn approve(&mut self, label: &str, request_id: Option<&str>) -> Result<Approval, String> {
        let pending = self.editors.get_mut(label).and_then(|editor| editor.pending.as_mut())
            .ok_or_else(|| CANCELLED.to_owned())?;
        if request_id.is_some_and(|id| id != pending.request.request_id) {
            return Err(CANCELLED.to_owned());
        }
        if pending.completion.is_some() {
            return Err("This workspace close request has already been acknowledged.".to_owned());
        }
        let (sender, receiver) = channel(1);
        pending.completion = Some(sender);
        let request_id = pending.request.request_id.clone();
        let close_window = pending.close_window;
        let mut effects = Effects::default();
        if !close_window {
            self.advance(&mut effects);
        }
        Ok(Approval { receiver, request_id, close_window, effects })
    }

    pub fn window_closed(&mut self, label: &str, request_id: &str, result: Completion) -> Effects {
        let Some(pending) = self.editors.get(label).and_then(|editor| editor.pending.as_ref()) else {
            return Effects::default();
        };
        if pending.request.request_id != request_id {
            return Effects::default();
        }
        if pending.cohort.is_some() {
            if result.is_err() {
                return self.cancel(label, Some(request_id));
            }
            let mut effects = Effects::default();
            self.advance(&mut effects);
            return effects;
        }
        let mut effects = Effects::default();
        if let Some(pending) = self.editors.get_mut(label).and_then(|editor| editor.pending.take()) {
            if let Some(sender) = pending.completion {
                effects.replies.push((sender, result));
            }
        }
        effects
    }

    fn release_global(&mut self, cancelled: bool) -> Effects {
        let Some(cohort) = self.cohort.take() else { return Effects::default(); };
        self.exit_approved = false;
        let mut effects = Effects::default();
        for (label, editor) in &mut self.editors {
            if editor.pending.as_ref().is_some_and(|pending| pending.cohort == Some(cohort.id)) {
                if let Some(pending) = editor.pending.take() {
                    if cancelled || pending.completion.is_none() {
                        effects.cancelled.push(Notice { label: label.clone(), request: pending.request });
                    }
                    if let Some(sender) = pending.completion {
                        let result = if cancelled { Err(CANCELLED.to_owned()) } else { Ok(()) };
                        effects.replies.push((sender, result));
                    }
                }
            }
        }
        if let Some(external) = cohort.external {
            if let Some(sender) = external.preparation {
                effects.replies.push((sender, Err(CANCELLED.to_owned())));
            }
            if external.quit_requested {
                effects.append(self.begin_global(Action::Quit));
            } else {
                for label in external.deferred_closes {
                    if self.editors.get(&label).is_some_and(|editor| editor.ready && editor.pending.is_none()) {
                        effects.notices.push(self.make_pending(&label, Action::Close, None));
                    }
                }
            }
        }
        effects
    }

    fn abort_global(&mut self) -> Effects {
        self.release_global(true)
    }

    pub fn cancel(&mut self, label: &str, request_id: Option<&str>) -> Effects {
        let Some(pending) = self.editors.get(label).and_then(|editor| editor.pending.as_ref()) else {
            return Effects::default();
        };
        if request_id.is_some_and(|id| id != pending.request.request_id) {
            return Effects::default();
        }
        if pending.cohort.is_some() {
            if let Some(cohort) = &mut self.cohort {
                if matches!(cohort.stage, Stage::Locking | Stage::ExternalWrite) {
                    // Do not release editors while an authorized durable worker can still run.
                    cohort.cancelled = true;
                    self.exit_approved = false;
                    return Effects::default();
                }
            }
            return self.abort_global();
        }
        let mut effects = Effects::default();
        if let Some(pending) = self.editors.get_mut(label).and_then(|editor| editor.pending.take()) {
            effects.cancelled.push(Notice { label: label.to_owned(), request: pending.request });
            if let Some(sender) = pending.completion {
                effects.replies.push((sender, Err(CANCELLED.to_owned())));
            }
        }
        effects
    }

    pub fn cancel_lock_for_activity(&mut self) -> Effects {
        if self.cohort.as_ref().is_some_and(|cohort| {
            cohort.action == Action::Lock && cohort.stage == Stage::Collecting && cohort.external.is_none()
        }) {
            self.abort_global()
        } else {
            Effects::default()
        }
    }

    pub fn notice_is_pending(&self, notice: &Notice) -> bool {
        self.editors.get(&notice.label).and_then(|editor| editor.pending.as_ref())
            .is_some_and(|pending| pending.request.request_id == notice.request.request_id)
    }

    pub fn lock_action(&self, id: u64) -> Option<Action> {
        self.cohort.as_ref().filter(|cohort| {
            cohort.id == id && cohort.stage == Stage::Locking && !cohort.cancelled
        }).map(|cohort| cohort.action)
    }

    pub fn finish_lock(&mut self, id: u64, success: bool) -> Effects {
        let Some(cohort) = &self.cohort else { return Effects::default(); };
        if cohort.id != id || cohort.stage != Stage::Locking {
            return Effects::default();
        }
        if !success || cohort.cancelled {
            return self.abort_global();
        }
        if cohort.action == Action::Quit || !self.all_approved() {
            if let Some(cohort) = &mut self.cohort {
                cohort.stage = Stage::Collecting;
            }
            let mut effects = Effects::default();
            self.advance(&mut effects);
            return effects;
        }
        self.release_global(false)
    }

    pub fn destroyed(&mut self, label: &str) -> Effects {
        let Some(editor) = self.editors.remove(label) else { return Effects::default(); };
        let owner_aborts = self.cohort.as_ref().is_some_and(|cohort| {
            cohort.stage != Stage::ExternalWrite
                && cohort.external.as_ref().is_some_and(|external| external.caller == label)
        });
        let mut effects = if owner_aborts { self.abort_global() } else { Effects::default() };
        if let Some(pending) = editor.pending {
            if let Some(sender) = pending.completion {
                effects.replies.push((sender, Ok(())));
            } else if self.cohort.as_ref().is_some_and(|cohort| pending.cohort == Some(cohort.id)) {
                if let Some(cohort) = &mut self.cohort {
                    if matches!(cohort.stage, Stage::Locking | Stage::ExternalWrite) {
                        cohort.cancelled = true;
                    } else {
                        effects.append(self.abort_global());
                    }
                }
            }
        }
        if let Some(cohort) = &mut self.cohort {
            cohort.participants.remove(label);
        }
        self.advance(&mut effects);
        effects
    }
}

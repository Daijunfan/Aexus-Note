use super::{
    channel, Action, BTreeSet, Cohort, Coordinator, Effects, ExternalWrite, Preparation,
    Stage, CANCELLED,
};

impl Coordinator {
    pub fn begin_external_write(&mut self, caller: &str, action: Action) -> Result<Preparation, String> {
        if self.cohort.is_some() {
            return Err("Wait for the current workspace save barrier before continuing.".to_owned());
        }
        let editor = self.editors.get(caller)
            .filter(|editor| editor.ready)
            .ok_or_else(|| "Wait for this editor to finish initializing before continuing.".to_owned())?;
        if editor.pending.is_some() {
            return Err("Finish closing this window before continuing.".to_owned());
        }
        let id = self.next_id();
        let (sender, receiver) = channel(1);
        self.cohort = Some(Cohort {
            id,
            action,
            participants: BTreeSet::new(),
            stage: Stage::Collecting,
            cancelled: false,
            external: Some(ExternalWrite {
                caller: caller.to_owned(),
                preparation: Some(sender),
                quit_requested: false,
                deferred_closes: BTreeSet::new(),
            }),
        });
        let labels = self.editors.iter().filter(|(_, editor)| editor.ready)
            .map(|(label, _)| label.clone()).collect::<Vec<_>>();
        let mut effects = Effects::default();
        for label in labels {
            self.join_cohort(&label, &mut effects);
        }
        self.advance(&mut effects);
        Ok(Preparation { id, receiver, effects })
    }

    pub fn claim_external_write(&mut self, id: u64) -> Result<bool, String> {
        let Some(cohort) = &self.cohort else { return Err(CANCELLED.to_owned()); };
        if cohort.id != id || cohort.external.is_none() || cohort.cancelled {
            return Err(CANCELLED.to_owned());
        }
        if cohort.stage == Stage::Collecting {
            // A newly ready editor invalidated the notification already in transit.
            return Ok(false);
        }
        if cohort.stage != Stage::Prepared || !self.all_approved() {
            return Err(CANCELLED.to_owned());
        }
        if let Some(cohort) = &mut self.cohort {
            cohort.stage = Stage::ExternalWrite;
            if let Some(external) = &mut cohort.external {
                external.preparation = None;
            }
        }
        Ok(true)
    }

    pub fn finish_external_write(&mut self, id: u64, success: bool) -> Effects {
        let Some(cohort) = &self.cohort else { return Effects::default(); };
        if cohort.id != id || cohort.external.is_none() {
            return Effects::default();
        }
        let cancelled = !success || cohort.cancelled || cohort.stage != Stage::ExternalWrite;
        // Only the guard owning the actual durable worker can release this phase.
        // Pending close/quit requests are replayed after the worker has finished.
        self.release_global(cancelled)
    }
}

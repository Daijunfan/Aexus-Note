use crate::args::GlobalArgs;
use crate::error::{CliError, Result};
use crate::input::resolve_path;
use aexus_note_core::AexusStore;
use serde_json::Value;
use std::path::PathBuf;

/// Only the top-level argument dispatcher chooses the opening policy.
/// Neither an operation name nor a caller-controlled payload can switch it.
pub enum Client {
    Command,
    Rpc,
}

/// One lazy store per CLI process; JSON-lines requests share its unlock session.
pub struct Session {
    path: PathBuf,
    client: Client,
    store: Option<AexusStore>,
}

impl Session {
    pub fn new(arguments: &GlobalArgs, client: Client) -> Self {
        let explicit = arguments.db.clone().or_else(|| std::env::var("AEXUS_DB_PATH").ok());
        let path = explicit.as_deref().filter(|p| !p.trim().is_empty())
            .map(resolve_path).unwrap_or_else(aexus_note_core::default_database_path);
        Self { path, client, store: None }
    }

    pub fn db_path(&self) -> &std::path::Path {
        &self.path
    }

    /// Draining the host notification queue must never open or refresh a store.
    pub fn take_revoked_note_ids(&mut self) -> Vec<String> {
        self.store.as_mut().map_or_else(Vec::new, AexusStore::take_revoked_note_ids)
    }

    pub fn request(&mut self, operation: &str, payload: Value) -> Result<Value> {
        if aexus_note_canvas::is_pure_operation(operation) {
            return aexus_note_canvas::execute(operation, payload).map_err(CliError::backend);
        }
        if self.store.is_none() {
            let store = match self.client {
                Client::Command => AexusStore::open_cli(&self.path),
                Client::Rpc => AexusStore::open(&self.path),
            };
            self.store = Some(store.map_err(CliError::core)?);
        }
        self.store.as_mut().ok_or_else(|| CliError::runtime("Database session could not be opened."))?
            .execute(operation, payload).map_err(CliError::core)
    }
}

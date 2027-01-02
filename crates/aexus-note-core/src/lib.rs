//! Shared domain and Schema v7 persistence boundary for desktop and CLI clients.
//!
//! A store is a serial writer session. SQLite WAL allows independent processes
//! and read connections to coexist; every mutating request commits atomically.
use std::fs;
use std::path::{Path, PathBuf};

use rusqlite::Connection;
use serde_json::{json, Value};

mod asset_files;
mod asset_references;
mod assets;
mod attachment_commands;
mod audio_duration;
mod backups;
mod catalog;
mod command_ids;
mod crypto;
mod database;
mod detached_assets;
mod document;
mod export_paths;
mod folders;
mod formula;
mod formula_display;
mod history;
mod localization;
mod managed_store;
mod notes;
mod page_tree;
mod pages;
mod search;
mod settings;
mod showcase;
mod smart_folders;
mod studios;
mod tags;
mod templates;
mod util;
mod workspace;
mod workspace_query;

mod entity_preview;
mod error;
pub use backups::{inspect_backup_manifest, PendingImport};
pub use error::{Error, Result};
pub use formula_display::format_formula_display;
pub use localization::system_prefers_english;
pub use managed_store::{
    ImportFileId, PendingStorageMigration, StorageDirInspection, StorageStats,
    MANAGED_DATABASE_FILENAME,
};

enum RequestKind { Read, Export, Write, Purge, Retention }

#[derive(Clone, Copy, PartialEq, Eq)]
enum Client { Workspace, PublicCli }

pub struct AexusStore {
    path: PathBuf,
    ownership: Option<managed_store::Ownership>,
    client: Client,
    read_only: bool,
    conn: Connection,
    sessions: crypto::SessionState,
    revision: u64,
    data_version: i64,
    host_managed_session_expiry: bool,
    search_cache_warm: bool,
    maintenance_warnings: Vec<String>,
}

impl AexusStore {
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        Self::open_for(path.as_ref(), Client::Workspace)
    }

    /// Public CLI commands do not create a Notes folder by simply inspecting a store.
    /// Native hosts and JSON RPC sessions continue using the workspace opener.
    pub fn open_cli(path: impl AsRef<Path>) -> Result<Self> {
        Self::open_for(path.as_ref(), Client::PublicCli)
    }

    /// Pure read-only opener with Workspace/RPC semantics for sandboxed read-only queries.
    /// Skips directory creation, WAL mode toggling, migrations, and builtin template seeding.
    pub fn open_readonly(path: impl AsRef<Path>) -> Result<Self> {
        Self::open_readonly_for(path.as_ref(), Client::Workspace)
    }

    /// Pure read-only CLI opener for sandboxed processes (e.g. Codex read-only sandbox).
    /// Skips directory creation, WAL mode toggling, migrations, and builtin template seeding.
    pub fn open_cli_readonly(path: impl AsRef<Path>) -> Result<Self> {
        Self::open_readonly_for(path.as_ref(), Client::PublicCli)
    }

    fn open_readonly_for(path: &Path, client: Client) -> Result<Self> {
        let path = path.to_path_buf();
        let path = match path.to_str() {
            Some(raw) if raw.starts_with('~') => util::expanded_path(raw)?,
            _ => path,
        };
        let conn = database::open_readonly(&path)?;
        let data_version = conn.query_row("PRAGMA data_version", [], |row| row.get(0))?;
        Ok(Self {
            path,
            conn,
            sessions: crypto::SessionState::default(),
            revision: 0,
            data_version,
            ownership: None,
            client,
            read_only: true,
            host_managed_session_expiry: false,
            search_cache_warm: false,
            maintenance_warnings: Vec::new(),
        })
    }

    /// Upgrades a read-only store handle to read-write in place while preserving its
    /// unlocked encryption `SessionState` (and revalidating against any external DB changes).
    pub fn upgrade_to_read_write(&mut self) -> Result<()> {
        if !self.read_only {
            return Ok(());
        }
        let (conn, data_version) = Self::open_rw_connection(&self.path, self.client)?;
        self.conn = conn;
        self.read_only = false;
        self.data_version = data_version;
        self.search_cache_warm = false;
        if let Err(error) = crypto::revalidate_external_change(&self.conn, &mut self.sessions) {
            self.maintenance_warnings.push(error.to_string());
            self.sessions.reset();
        }
        Ok(())
    }

    fn open_rw_connection(path: &Path, client: Client) -> Result<(Connection, i64)> {
        let conn = database::open(path)?;
        conn.execute_batch("BEGIN IMMEDIATE")?;
        let folder = match client {
            Client::Workspace => notes::default_folder(&conn).map(|_| ()),
            Client::PublicCli => Ok(()),
        };
        match folder.and_then(|()| templates::seed_builtins(&conn)) {
            Ok(_) => conn.execute_batch("COMMIT")?,
            Err(error) => {
                let _ = conn.execute_batch("ROLLBACK");
                return Err(error);
            }
        }
        let data_version = conn.query_row("PRAGMA data_version", [], |row| row.get(0))?;
        Ok((conn, data_version))
    }

    fn open_for(path: &Path, client: Client) -> Result<Self> {
        let path = path.to_path_buf();
        let path = match path.to_str() {
            Some(raw) if raw.starts_with('~') => util::expanded_path(raw)?,
            _ => path,
        };
        let (conn, data_version) = Self::open_rw_connection(&path, client)?;
        Ok(Self {
            path, conn, sessions: crypto::SessionState::default(), revision: 0, data_version,
            ownership: None, client, read_only: false,
            host_managed_session_expiry: false,
            search_cache_warm: false,
            maintenance_warnings: Vec::new(),
        })
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    /// Flush WAL state and write a standalone pre-update SQLite snapshot beside the workspace.
    /// Keeps only the 3 newest pre-update snapshots to bound disk usage.
    pub fn prepare_for_update(&self, current_version: &str) -> Result<PathBuf> {
        let _ = self.conn.query_row("PRAGMA wal_checkpoint(TRUNCATE);", [], |row| row.get::<_, i64>(0));
        let parent = self.path.parent().unwrap_or_else(|| Path::new("."));
        let backup_dir = parent.join("pre-update-backups");
        fs::create_dir_all(&backup_dir)?;
        let sanitized: String = current_version
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() || c == '.' || c == '-' { c } else { '_' })
            .collect();
        let version_tag = if sanitized.is_empty() { "unknown" } else { &sanitized };
        let stamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis())
            .unwrap_or(0);
        let temp_path = backup_dir.join(format!(".aexus_notes-v{version_tag}-{stamp}.sqlite.tmp"));
        let final_path = backup_dir.join(format!("aexus_notes-v{version_tag}-{stamp}.sqlite"));
        let _ = fs::remove_file(&temp_path);
        let write_result = (|| -> Result<()> {
            let mut dest = Connection::open(&temp_path)?;
            {
                let backup = rusqlite::backup::Backup::new(&self.conn, &mut dest)?;
                backup.run_to_completion(256, std::time::Duration::from_millis(10), None)?;
            }
            let _ = dest.query_row("PRAGMA journal_mode = DELETE;", [], |row| row.get::<_, String>(0));
            drop(dest);
            fs::rename(&temp_path, &final_path)?;
            Ok(())
        })();
        if write_result.is_err() {
            let _ = fs::remove_file(&temp_path);
            let _ = fs::remove_file(format!("{}-wal", temp_path.display()));
            let _ = fs::remove_file(format!("{}-shm", temp_path.display()));
            write_result?;
        }
        // Retain only the 3 newest pre-update snapshots.
        if let Ok(entries) = fs::read_dir(&backup_dir) {
            let mut snapshots: Vec<(std::time::SystemTime, PathBuf)> = entries
                .filter_map(|entry| entry.ok())
                .filter_map(|entry| {
                    let path = entry.path();
                    let name = path.file_name()?.to_str()?;
                    if name.starts_with("aexus_notes-v") && name.ends_with(".sqlite") {
                        let modified = entry.metadata().ok()?.modified().ok()?;
                        Some((modified, path))
                    } else {
                        None
                    }
                })
                .collect();
            snapshots.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| b.1.cmp(&a.1)));
            for (_, stale) in snapshots.into_iter().skip(3) {
                let _ = fs::remove_file(stale);
            }
        }
        Ok(final_path)
    }

    pub fn projection_revision(&self) -> u64 { self.revision }

    pub fn gui_reload_signal(&self) -> Result<Option<Vec<u8>>> {
        settings::metadata(&self.conn, "gui_reload_signal")
    }

    /// Drain only actual protected-session revocations; never renew, validate or query.
    pub fn take_revoked_note_ids(&mut self) -> Vec<String> {
        self.sessions.take_revoked_note_ids()
    }

    /// True while any protected note is unlocked or a master password session is cached.
    pub fn has_active_sessions(&self) -> bool {
        self.sessions.has_active_sessions()
    }

    /// The native host owns trusted activity and flushes every editor before closing.
    pub fn set_host_managed_session_expiry(&mut self, enabled: bool) {
        self.host_managed_session_expiry = enabled;
    }

    /// Native hosts may call this on an idle timer and notify views when true.
    pub fn refresh_session_visibility(&mut self) -> Result<bool> {
        let timeout = if self.host_managed_session_expiry {
            0.0
        } else {
            let preferences = settings::load(&self.conn)?;
            util::number_or(&preferences,"autoLockMinutes",5.0)
        };
        let mut changed = self.sessions.begin(timeout);
        let version: i64 = self.conn.query_row("PRAGMA data_version",[],|row|row.get(0))?;
        if version != self.data_version {
            self.data_version = version;
            changed = true;
            if self.search_cache_warm {
                match catalog::invalidate_search(&self.conn) {
                    Ok(()) => self.search_cache_warm = false,
                    Err(error) => self.maintenance_warnings.push(error.to_string()),
                }
            }
            if let Err(error) = crypto::revalidate_external_change(&self.conn,&mut self.sessions) {
                self.maintenance_warnings.push(error.to_string());
                self.sessions.reset();
            }
        }
        if changed { self.revision = self.revision.saturating_add(1); }
        Ok(changed)
    }

    pub fn execute(&mut self, operation: &str, payload: Value) -> Result<Value> {
        let operation = canonical_operation(operation);
        let mut payload = if payload.is_null() { json!({}) } else { payload };
        if !payload.is_object() {
            return Err(Error::Message("Operation payload must be a JSON object".into()));
        }
        if operation.starts_with("note.") && payload.get("id").is_none() {
            if let Some(id) = payload.get("noteId").cloned() {
                payload["id"] = id;
            }
        }
        command_ids::normalize(&operation,&mut payload)?;
        let files = asset_files::FileTransaction::begin()?;
        if operation.starts_with("backup.") || operation == "database.import" {
            self.refresh_session_visibility()?;
            if self.read_only && operation != "backup.inspect" {
                return Err(self.recover(files, Error::Message("Database is opened read-only".into()), false));
            }
            let value = match backups::execute(&mut self.conn, &operation, &payload) {
                Ok(value) => value,
                Err(error) => return Err(self.recover(files, error, false)),
            };
            self.maintenance_warnings.extend(files.commit());
            if operation != "backup.create" && operation != "backup.inspect" {
                self.sessions.reset();
                self.revision = self.revision.saturating_add(1);
                if self.search_cache_warm {
                    match catalog::invalidate_search(&self.conn) {
                        Ok(()) => self.search_cache_warm = false,
                        Err(error) => self.maintenance_warnings.push(error.to_string()),
                    }
                }
                if let Err(error) = notes::invalidate_fts_cache(&self.conn) {
                    self.maintenance_warnings.push(error.to_string());
                }
            }
            return Ok(value);
        }
        let read_only_op = is_read_only_operation(&operation, &payload);
        let publishes_files=(payload.get("path").is_some()||payload.get("directory").is_some()) && (operation.ends_with(".export")||operation=="note.exportAll");
        let kind = match operation.as_str() {
            "note.purge" | "tree.purge" | "trash.purge" | "trash.empty" | "pages.purge" => RequestKind::Purge,
            "canvas.pair.set" | "canvas.elementBinding.set" | "canvas.elementBinding.delete" |
            "tree.insertSubpageLink" => RequestKind::Write,
            _ if !read_only_op => RequestKind::Write,
            _ if publishes_files => RequestKind::Export,
            _ => RequestKind::Read,
        };
        if self.read_only && !matches!(kind, RequestKind::Read | RequestKind::Export) {
            return Err(self.recover(files, Error::Message("Database is opened read-only".into()), false));
        }
        let refresh_visibility = !matches!(operation.as_str(), "security.status" | "settings.resolvedLanguage");
        self.transact(files, kind, refresh_visibility, |store| {
            export_paths::validate(&store.conn, &operation, &payload)?;
            store.dispatch(&operation, &payload)
        })
    }

    fn expire_deleted_notes_at(&mut self, now: f64) -> Result<Value> {
        let files = asset_files::FileTransaction::begin()?;
        self.transact(files, RequestKind::Retention, true, |store| page_tree::expire_notes(&store.conn, now))
    }

    fn transact(
        &mut self, files: asset_files::FileTransaction, kind: RequestKind,
        refresh_visibility: bool,
        request: impl FnOnce(&mut Self) -> Result<Value>,
    ) -> Result<Value> {
        let begin = if matches!(kind, RequestKind::Read) || self.read_only { "BEGIN DEFERRED" } else { "BEGIN IMMEDIATE" };
        if let Err(error) = self.conn.execute_batch(begin) {
            return Err(self.recover(files, error.into(), false));
        }
        let visible_before = self.sessions.unlocked_ids();
        // Check `PRAGMA data_version` and revalidate external ciphertext changes AFTER
        // acquiring the transaction snapshot to eliminate TOCTOU races between check and read.
        if refresh_visibility {
            if let Err(error) = self.refresh_session_visibility() {
                let error = self.recover(files, error, true);
                self.sessions.finish(false);
                if visible_before != self.sessions.unlocked_ids() {
                    self.revision = self.revision.saturating_add(1);
                }
                return Err(error);
            }
        }
        let result = request(self).and_then(|value| {
            // Arbitrary documents and settings may contain keys named like
            // cleanup metadata. Only dedicated purge handlers own that data.
            let mut removed = Vec::new();
            if matches!(kind, RequestKind::Purge | RequestKind::Retention) {
                self.defer_purged_assets(&value)?;
                if let Some(ids) = value["purgedNoteIds"].as_array() {
                    removed.extend(ids.iter().filter_map(Value::as_str).map(str::to_owned));
                }
            }
            self.conn.execute_batch("COMMIT")?;
            Ok((value, removed))
        });
        match result {
            Ok((value, removed)) => {
                self.sessions.finish(true);
                self.sessions.revoke_removed(&removed);
                let visibility_changed = visible_before != self.sessions.unlocked_ids();
                let changed = match kind {
                    RequestKind::Write | RequestKind::Purge => true,
                    RequestKind::Retention => value["count"].as_u64().is_some_and(|count| count > 0),
                    RequestKind::Read | RequestKind::Export => false,
                };
                self.maintenance_warnings.extend(files.commit());
                if changed || visibility_changed {
                    self.revision = self.revision.saturating_add(1);
                    if self.search_cache_warm {
                        // Cache invalidation occurs after durability; its failure is diagnostic.
                        match catalog::invalidate_search(&self.conn) {
                            Ok(()) => self.search_cache_warm = false,
                            Err(error) => self.maintenance_warnings.push(error.to_string()),
                        }
                    }
                }
                Ok(value)
            }
            Err(error) => {
                let error = self.recover(files, error, true);
                self.sessions.finish(false);
                if visible_before != self.sessions.unlocked_ids() {
                    self.revision = self.revision.saturating_add(1);
                }
                Err(error)
            }
        }
    }

    /// Restore predecessors before releasing a writer lock we acquired. Backup
    /// operations manage their own SQL boundary; a failed BEGIN owns no lock.
    /// Keep recovery paths visible even to a one-shot CLI process.
    fn recover(&mut self, files: asset_files::FileTransaction, error: Error, owns_sql: bool) -> Error {
        let mut warnings = files.rollback();
        if owns_sql && !self.conn.is_autocommit() {
            if let Err(rollback) = self.conn.execute_batch("ROLLBACK") {
                warnings.push(format!("SQLite rollback failed: {rollback}"));
            }
        }
        self.maintenance_warnings.extend(warnings.iter().cloned());
        error.with_recovery_warnings(warnings)
    }

    fn defer_purged_assets(&self, value: &Value) -> Result<()> {
        if self.path == Path::new(":memory:") && std::env::var_os("AEXUS_ATTACHMENTS_DIR").is_none() {
            return Ok(());
        }
        asset_references::defer_purged(&self.conn,value)
    }

    fn dispatch(&mut self, operation: &str, payload: &Value) -> Result<Value> {
        match operation {
            "entity.preview.batch" => entity_preview::batch(&self.conn, payload),
            "help.loadShowcase" => showcase::execute(&self.conn,payload),
            "studio.bootstrap" => showcase::bootstrap(&self.conn, payload),
            "gui.reload" => {
                let entity=util::optional_str(payload,"entity").unwrap_or("all");
                let signal=json!({"id":util::new_id(),"entity":entity,"requestedAt":util::now()});
                settings::set_metadata(&self.conn,"gui_reload_signal",Some(&serde_json::to_vec(&signal)?))?;
                Ok(json!({"requested":true,"notified":true,"dbPath":self.path,"entity":entity}))
            },
            "status" => {
                if payload.get("lightweight").and_then(Value::as_bool) == Some(true) {
                    let data_version: i64 = self.conn.query_row("PRAGMA data_version", [], |row| row.get(0))?;
                    Ok(json!({ "dataVersion": data_version }))
                } else {
                    catalog::status(&self.conn, &self.path, false, &self.maintenance_warnings)
                }
            },
            "doctor" => catalog::doctor(&self.conn,&self.path,payload,&self.maintenance_warnings),
            "catalog.snapshot" => catalog::snapshot(&self.conn,payload,self.revision),
            "note.list" if self.client == Client::PublicCli => notes::list_rows(&self.conn,payload,true),
            "note.elements.list" => {
                let note = crypto::note_get(&self.conn, &mut self.sessions, util::required_str(payload, "noteId")?)?;
                notes::elements(&self.conn, &note)
            }
            "note.get" => crypto::note_get(&self.conn,&mut self.sessions,util::required_str(payload,"id")?),
            "note.compileToCanvas" => {
                let id=util::required_str(payload,"id")?;
                let note=crypto::note_get(&self.conn,&mut self.sessions,id)?;
                let (diagram,document)=studios::compile_note(&self.conn,payload,&note)?;
                if let Some(document)=document {
                    let update=json!({"id":id,"document":document});
                    if note["isLocked"].as_bool()==Some(true) { crypto::save_locked(&self.conn,&mut self.sessions,&update)?; }
                    else { notes::execute(&self.conn,"note.update",&update)?; }
                }
                Ok(diagram)
            },
            "note.export" => {
                let note = crypto::note_get(&self.conn,&mut self.sessions,util::required_str(payload,"id")?)?;
                notes::export_authorized(payload,&note)
            },
            "note.update" if crypto::is_locked(&self.conn,util::required_str(payload,"id")?)? =>
                crypto::save_locked(&self.conn,&mut self.sessions,payload),
            "note.update" => {
                let mut note = notes::execute(&self.conn, operation, payload)?;
                crypto::project_unlocked_subpages(&self.conn, &self.sessions, &mut note["document"])?;
                Ok(note)
            }
            "note.connection.set" =>
                crypto::set_note_connection(&self.conn,&mut self.sessions,payload),
            "note.lock" if self.client == Client::PublicCli =>
                crypto::lock_cli(&self.conn,&mut self.sessions,payload),
            "note.unlock" | "note.removeLock" if self.client == Client::PublicCli =>
                crypto::unlock_cli(&self.conn,&mut self.sessions,operation,payload),
            "note.lock" | "note.unlock" | "note.close" | "note.removeLock" =>
                crypto::execute(&self.conn,&mut self.sessions,operation,payload),
            "note.delete" | "note.restore" | "note.purge" | "note.duplicate" | "note.move" => {
                let result = workspace::execute(&self.conn,operation,payload)?;
                if operation == "note.delete" {
                    crypto::revoke_deleted_sessions(&self.conn, &mut self.sessions)?;
                }
                Ok(result)
            }
            "search" if payload["mode"].as_str() == Some("omni") =>
                search::omni_search(&self.conn, payload),
            "search" => {
                let mut result = notes::execute(&self.conn,operation,payload)?;
                catalog::complete_search(&self.conn, payload, &mut result, self.client)?;
                self.search_cache_warm = true;
                Ok(result)
            }
            _ if operation.starts_with("security.") =>
                crypto::execute(&self.conn,&mut self.sessions,operation,payload),
            _ if operation.starts_with("settings.") => settings::execute(&self.conn,operation,payload),
            _ if operation.starts_with("attachment.") => {
                let valid = crypto::validated_unlocked_ids(&self.conn,&mut self.sessions)?;
                attachment_commands::execute(&self.conn,&mut self.sessions,operation,payload,&valid)
            },
            "canvas.compileToNote" => {
                let mut readable = std::collections::HashMap::new();
                for id in crypto::validated_unlocked_ids(&self.conn,&mut self.sessions)? {
                    readable.insert(id.clone(),crypto::note_get(&self.conn,&mut self.sessions,&id)?);
                }
                studios::compile_canvas(&self.conn,payload,&readable)
            },
            "template.create" if payload.get("noteId").is_some_and(|id| !id.is_null())=>{
                let note=crypto::note_get(&self.conn,&mut self.sessions,util::required_str(payload,"noteId")?)?;
                templates::create_from_authorized(&self.conn,payload,&note)
            },
            _ if operation.starts_with("template.") => templates::execute(&self.conn,operation,payload),
            _ if ["workspace.","pages.","blocks.","tree.","trash."].iter().any(|prefix| operation.starts_with(*prefix)) => {
                let result = workspace::execute(&self.conn,operation,payload)?;
                if matches!(operation, "tree.delete" | "pages.delete") {
                    crypto::revoke_deleted_sessions(&self.conn, &mut self.sessions)?;
                }
                Ok(result)
            }
            _ if self.client == Client::PublicCli && operation.starts_with("canvas.") =>
                studios::cli_canvas(&self.conn,&mut self.sessions,operation,payload),
            _ if ["canvas.","topology.","mindmap.","cross-link.","crosslink."].iter().any(|prefix| operation.starts_with(*prefix)) =>
                studios::execute_with_session(&self.conn,&mut self.sessions,operation,payload),
            _ if ["note.","folder.","tag.","smart-folder.","task."].iter().any(|prefix| operation.starts_with(*prefix)) => {
                let result = notes::execute(&self.conn,operation,payload)?;
                if operation == "folder.delete" {
                    crypto::revoke_deleted_sessions(&self.conn, &mut self.sessions)?;
                }
                Ok(result)
            }
            _ => Err(Error::Message(format!("Unknown operation: {operation}"))),
        }
    }
}

fn canonical_operation(operation: &str) -> String {
    match operation {
        "note.save" => "note.update".into(),
        "page.list" | "page.get" | "page.create" | "page.update" | "page.delete" => operation.replacen("page.","pages.",1),
        _ => operation.replace("canvas.detached-note.","canvas.detached.")
            .replace("topology.detached-note.","topology.detached."),
    }
}

/// True when `operation` with `payload` only reads from SQLite and can safely use a read-only connection.
pub fn is_read_only_operation(operation: &str, payload: &Value) -> bool {
    let op = canonical_operation(operation);
    if op == "backup.inspect" {
        return true;
    }
    if op.starts_with("backup.") || op == "database.import" {
        return false;
    }
    is_read_only(&op) && !(op == "doctor" && util::bool_or(payload, "pruneLinks", false))
}

fn is_read_only(operation: &str) -> bool {
    matches!(operation,
        "topology.bindingsByNote" | "canvas.pair.getByNote" | "canvas.elementBinding.list" |
        "canvas.cells.list" | "note.elements.list" |
        "entity.preview.batch" | "status" | "doctor" | "catalog.snapshot" | "search" | "note.history" |
        "note.history.diff" | "note.links" | "note.outgoingLinks" | "note.backlinks" | "note.export" |
        "note.exportAll" | "note.unlock" | "note.close" | "security.verifyPassword" | "security.status" |
        "workspace.query" | "workspace.summary" | "workspace.formula.evaluate" |
        "workspace.export" | "workspace.export.csv" | "workspace.export.markdown" |
        "pages.todos" | "blocks.synced.references" | "settings.resolvedLanguage" | "topology.findByNote" |
        "smart-folder.evaluate" | "tag.notes" | "attachment.source" | "attachment.export" | "template.preview"
    ) || operation.ends_with(".list") || operation.ends_with(".get") ||
        operation.ends_with(".export") || operation.ends_with(".backlinks")
}

pub fn default_database_path() -> PathBuf {
    if let Some(raw) = std::env::var_os("AEXUS_DB_PATH").filter(|raw| !raw.is_empty()) {
        if let Some(raw) = raw.to_str() {
            if let Ok(path) = util::expanded_path(raw) { return path; }
        }
        return PathBuf::from(raw);
    }
    directories::BaseDirs::new()
        .map(|dirs| dirs.data_local_dir().join("AexusNotes").join("aexus_notes.sqlite"))
        .unwrap_or_else(|| PathBuf::from("AexusNotes").join("aexus_notes.sqlite"))
}


/// Shared desktop event classification; session operations change visible projections.
pub fn operation_changes_projection(operation:&str)->bool{
    let operation=canonical_operation(operation);
    if matches!(operation.as_str(),"backup.create"|"backup.inspect"){return false;}
    matches!(operation.as_str(),"note.unlock"|"note.close")||!is_read_only(&operation)
}

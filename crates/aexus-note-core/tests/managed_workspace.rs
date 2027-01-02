//! Public host boundary. Each test uses only newly created, private v7 files.
use aexus_note_core::{AexusStore, ImportFileId, PendingImport, Result};
use rusqlite::{params, Connection};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File},
    io::{Read, Seek},
    path::{Path, PathBuf},
};
use tempfile::TempDir;
use uuid::Uuid;

struct Paths {
    current: PathBuf,
    source: PathBuf,
    managed: PathBuf,
    _temp: TempDir,
}

impl Paths {
    fn new() -> Result<Self> {
        assert!(
            std::env::var_os("AEXUS_ATTACHMENTS_DIR").is_none_or(|value| value.is_empty()),
            "Run the isolated fixtures without an attachment override",
        );
        let temp = tempfile::tempdir()?;
        let root = temp.path().canonicalize()?;
        let current = root.join("current");
        let source = root.join("源 #1 %");
        let managed = root.join("ImportedWorkspaces");
        for dir in [&current, &source, &managed] {
            fs::create_dir(dir)?;
        }
        Ok(Self {
            current: current.join("current.sqlite"),
            source: source.join("selected.sqlite"),
            managed,
            _temp: temp,
        })
    }

    fn pending(&self, current: &AexusStore) -> Result<PendingImport> {
        // The native selection captures this before staging, for both closed
        // files and live WAL readers. Activation accepts just the picker token.
        let selected = ImportFileId::read(&self.source)?;
        let pending = current.import_isolated(&self.source, &self.managed)?;
        assert!(pending.source_id() == &selected);
        assert!(pending.source_id() == &ImportFileId::read(&self.source)?);
        assert!(pending.summary().get("sourceId").is_none());
        Ok(pending)
    }

    fn assert_empty(&self) -> Result<()> {
        assert!(fs::read_dir(&self.managed)?.next().is_none());
        Ok(())
    }
}

#[test]
fn new_workspace_uses_system_language_and_reopens_with_the_saved_language() -> Result<()> {
    let paths = Paths::new()?;
    let mut store = AexusStore::open(&paths.current)?;
    assert_eq!(store.execute("settings.get", json!({}))?["language"], "system");
    for language in ["zhHans", "en", "system"] {
        store.execute("settings.update", json!({ "language": language }))?;
        drop(store);
        store = AexusStore::open(&paths.current)?;
        assert_eq!(store.execute("settings.get", json!({}))?["language"], language);
    }
    Ok(())
}

fn note(store: &mut AexusStore, title: &str) -> Result<String> {
    let id = Uuid::new_v4().to_string().to_uppercase();
    store.execute("note.create", json!({"id":id,"text":title}))?;
    Ok(id)
}

fn attach(store: &mut AexusStore, owner: &str) -> Result<Value> {
    store.execute("attachment.import", json!({
        "noteId":owner,"filename":"data.bin","dataBase64":"ZGF0YQ==","appendToDocument":true,
    }))
}

fn path_of(record: &Value) -> PathBuf {
    PathBuf::from(record["path"].as_str().expect("missing file path"))
}

fn fingerprint(file: &mut File) -> Result<[u8; 32]> {
    file.rewind()?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)?;
    Ok(Sha256::digest(bytes).into())
}

fn sidecar(database: &Path, suffix: &str) -> PathBuf {
    let mut path = database.as_os_str().to_owned();
    path.push(suffix);
    path.into()
}

fn assert_closed(database: &Path) -> Result<()> {
    for suffix in ["-wal", "-shm", "-journal"] {
        assert!(!sidecar(database, suffix).try_exists()?);
    }
    Ok(())
}

#[test]
fn closed_copy_cancels_then_commits_with_independent_attachment_owners() -> Result<()> {
    let paths = Paths::new()?;
    let mut current = AexusStore::open(&paths.current)?;
    let marker = note(&mut current, "current only")?;
    let mut source = AexusStore::open(&paths.source)?;
    let expired = note(&mut source, "old trash")?;
    let survivor = note(&mut source, "surviving owner")?;
    let first = attach(&mut source, &expired)?;
    let second = attach(&mut source, &survivor)?;
    source.execute("note.delete", json!({"id":expired}))?;
    drop(source);

    // Model an older library where two attachment IDs name one file. Keep
    // the no-longer-referenced physical file as a sentinel in the source.
    let shared = first["relativePath"].as_str().expect("source attachment path");
    let db = Connection::open(&paths.source)?;
    assert_eq!(db.execute("UPDATE notes SET deleted_at=1 WHERE id=?1", [&expired])?, 1);
    assert_eq!(db.execute(
        "UPDATE attachments SET relative_path=?1 WHERE id=?2",
        params![shared, second["id"].as_str().expect("attachment ID")],
    )?, 1);
    drop(db);
    let mut ordinary = AexusStore::open(&paths.source)?;
    assert_eq!(ordinary.expire_deleted_notes()?, json!({"skipped":true,"count":0}));
    assert_eq!(ordinary.execute("status", json!({}))?["counts"]["deletedNotes"], 1);
    drop(ordinary);
    assert_closed(&paths.source)?;
    let original = fingerprint(&mut File::open(&paths.source)?)?;

    let cancelled = paths.pending(&current)?;
    let discarded = cancelled.store().path().parent().expect("candidate directory").to_owned();
    assert_eq!(discarded.parent(), Some(paths.managed.as_path()));
    assert!(cancelled.store().path().is_file());

    // Simulate a replacement at the same path before activation. The old
    // file stays allocated so even a filesystem that recycles IDs has two
    // distinct regular files with identical contents. Rename only closed
    // source files and never rely on rename-over-existing on Windows.
    let held = paths.source.with_file_name("original.sqlite");
    fs::rename(&paths.source, &held)?;
    fs::copy(&held, &paths.source)?;
    assert_eq!(fingerprint(&mut File::open(&paths.source)?)?, original);
    assert!(cancelled.source_id() == &ImportFileId::read(&held)?);
    assert!(cancelled.source_id() != &ImportFileId::read(&paths.source)?);
    drop(cancelled);
    fs::remove_file(&paths.source)?;
    fs::rename(&held, &paths.source)?;
    assert!(!discarded.try_exists()?);
    paths.assert_empty()?;

    let pending = paths.pending(&current)?;
    let summary = pending.summary();
    let target = path_of(summary);
    assert_eq!(target, pending.store().path());
    assert_ne!(target, paths.current);
    assert_ne!(target, paths.source);
    assert_eq!(summary["sourcePath"], json!(paths.source));
    assert_eq!(summary["workspacePath"], json!(target.parent()));
    assert_eq!(summary["schemaVersion"], 7);
    assert_eq!(summary["noteCount"], 2);
    assert_eq!(summary["attachmentFiles"], 2);
    let (mut imported, summary) = pending.commit();
    assert_eq!(summary["imported"], true);
    let get = |store: &mut AexusStore, asset: &Value| {
        store.execute("attachment.get", json!({"id":asset["id"],"includeData":true}))
    };
    let left = get(&mut imported, &first)?;
    let right = get(&mut imported, &second)?;
    let left_path = path_of(&left);
    let right_path = path_of(&right);
    let private = target.parent().expect("workspace path").join("Attachments");
    assert_eq!(summary["attachmentsPath"], json!(private));
    for (asset, owner) in [(&left, &expired), (&right, &survivor)] {
        assert_eq!(asset["noteId"].as_str(), Some(owner.as_str()));
        assert_eq!(asset["dataBase64"], "ZGF0YQ==");
        assert!(path_of(asset).canonicalize()?.starts_with(&private));
    }
    assert!(!same_file::is_same_file(&left_path, &right_path)?);
    assert_eq!(imported.execute("status", json!({}))?["counts"]["deletedNotes"], 1);
    drop(imported);

    // An ordinary open confers no ownership, even at a valid selector path.
    let mut external = AexusStore::open(&target)?;
    assert_eq!(external.expire_deleted_notes()?["skipped"], true);
    drop(external);
    assert!(AexusStore::open_managed_import(&target, paths.current.parent().unwrap()).is_err());
    let mut reopened = AexusStore::open_managed_import(&target, &paths.managed)?;
    assert_eq!(reopened.expire_deleted_notes()?["purgedNoteIds"], json!([expired]));
    assert!(!left_path.try_exists()?);
    assert_eq!(get(&mut reopened, &second)?["dataBase64"], "ZGF0YQ==");
    assert_eq!(reopened.expire_deleted_notes()?["count"], 0);
    assert!(reopened.execute("note.get", json!({"id":marker})).is_err());
    assert_eq!(current.execute("note.get", json!({"id":marker}))?["title"], "current only");
    assert_eq!(current.execute("status", json!({}))?["counts"]["notes"], 1);
    assert_closed(&paths.source)?;
    assert_eq!(fingerprint(&mut File::open(&paths.source)?)?, original);
    for asset in [&first, &second] {
        let relative = asset["relativePath"].as_str().expect("original relative path");
        let path = paths.source.parent().unwrap().join(relative);
        assert_eq!(fs::read(path)?, b"data");
    }
    Ok(())
}

#[test]
fn live_wal_includes_committed_frames_without_inheriting_an_unlocked_session() -> Result<()> {
    let paths = Paths::new()?;
    let mut source = AexusStore::open(&paths.source)?;
    let locked = note(&mut source, "protected")?;
    let password = Uuid::new_v4().to_string();
    source.execute("security.setPassword", json!({"password":password}))?;
    source.execute("note.lock", json!({"id":locked,"password":password}))?;
    drop(source);
    assert_closed(&paths.source)?;
    // Same ID, password and ciphertext in the active store. A session leaked
    // during import would silently pass the ciphertext freshness check.
    fs::copy(&paths.source, &paths.current)?;
    let mut current = AexusStore::open(&paths.current)?;
    let unlock = json!({"id":locked,"password":password});
    assert_eq!(current.execute("note.unlock", unlock.clone())?["isUnlocked"], true);

    let mut source = AexusStore::open(&paths.source)?;
    let reader = Connection::open(&paths.source)?;
    let busy: i64 = reader.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |row| row.get(0))?;
    assert_eq!(busy, 0);
    let mut main = File::open(&paths.source)?;
    let before_write = fingerprint(&mut main)?;
    let marker = note(&mut source, "committed only in WAL")?;
    assert_eq!(fingerprint(&mut main)?, before_write);
    reader.execute_batch("BEGIN DEFERRED")?;
    let visible: bool = reader.query_row(
        "SELECT EXISTS(SELECT 1 FROM notes WHERE id=?1)", [&marker], |row| row.get(0),
    )?;
    assert!(visible);
    let mut wal = File::open(sidecar(&paths.source, "-wal"))?;
    let shm = sidecar(&paths.source, "-shm");
    assert!(wal.metadata()?.len() > 32 && shm.is_file());
    let frames = fingerprint(&mut wal)?;

    let (mut imported, summary) = paths.pending(&current)?.commit();
    assert_eq!(summary["noteCount"], 2);
    assert_eq!(imported.execute("note.get", json!({"id":marker}))?["title"], "committed only in WAL");
    assert!(current.execute("note.get", json!({"id":marker})).is_err());
    let hidden = imported.execute("note.get", json!({"id":locked}))?;
    assert_eq!(hidden["isLocked"], true);
    assert_eq!(hidden["isUnlocked"], false);
    assert!(hidden["document"].is_null());
    assert_eq!(current.execute("note.get", json!({"id":locked}))?["isUnlocked"], true);
    assert_eq!(imported.execute("note.unlock", unlock)?["isUnlocked"], true);
    assert_eq!(fingerprint(&mut main)?, before_write);
    assert_eq!(fingerprint(&mut wal)?, frames);
    assert!(shm.is_file());
    reader.execute_batch("ROLLBACK")?;
    drop(reader);
    drop(source);
    Ok(())
}

#[test]
fn invalid_sources_and_overlapping_destinations_never_publish_a_candidate() -> Result<()> {
    let paths = Paths::new()?;
    let mut current = AexusStore::open(&paths.current)?;
    let marker = note(&mut current, "keep current")?;
    let mut source = AexusStore::open(&paths.source)?;
    let owner = note(&mut source, "keep source")?;
    let record = attach(&mut source, &owner)?;
    drop(source);
    assert_closed(&paths.source)?;
    let directory = paths.source.parent().expect("source directory");
    let original = fingerprint(&mut File::open(&paths.source)?)?;
    let reject = |file: &Path, root: &Path| -> Result<()> {
        assert!(current.import_isolated(file, root).is_err(), "unexpected acceptance of {}", file.display());
        paths.assert_empty()
    };
    reject(directory, &paths.managed)?;
    reject(&paths.current, &paths.managed)?;
    reject(&paths.source, directory)?;
    reject(&paths.source, &directory.join("Attachments"))?;
    // PathBuf::join can collapse ".." for a verbatim Windows prefix.
    // Preserve its spelling so the public input validator sees the traversal.
    let mut traversal = paths.managed.as_os_str().to_owned();
    traversal.push(std::path::MAIN_SEPARATOR_STR);
    traversal.push("..");
    traversal.push(std::path::MAIN_SEPARATOR_STR);
    traversal.push("escape");
    reject(&paths.source, Path::new(&traversal))?;

    let alias = directory.join("hard-linked.sqlite");
    let selected = ImportFileId::read(&paths.source)?;
    fs::hard_link(&paths.source, &alias)?;
    assert!(ImportFileId::read(&alias).is_err());
    assert!(ImportFileId::read(&paths.source).is_err());
    reject(&alias, &paths.managed)?;
    fs::remove_file(alias)?;
    assert!(ImportFileId::read(&paths.source)? == selected);

    let corrupt = directory.join("corrupt.sqlite");
    fs::write(&corrupt, [0_u8; 256])?;
    reject(&corrupt, &paths.managed)?;

    let sentinel = directory.join("sentinel.bin");
    fs::write(&sentinel, b"data")?;
    for (name, sql) in [
        ("old", "PRAGMA user_version=6"),
        ("future", "PRAGMA user_version=8"),
        ("missing", "DROP TABLE smart_folders"),
        ("invalid-document", "UPDATE notes SET document_json=x'7b'"),
        ("escaped", "UPDATE attachments SET relative_path='../sentinel.bin'"),
        ("wrong-size", "UPDATE attachments SET byte_size=byte_size+1"),
    ] {
        let bad = directory.join(format!("{name}.sqlite"));
        fs::copy(&paths.source, &bad)?;
        Connection::open(&bad)?.execute_batch(sql)?;
        let before = fingerprint(&mut File::open(&bad)?)?;
        reject(&bad, &paths.managed)?;
        assert_eq!(fingerprint(&mut File::open(&bad)?)?, before);
        assert_closed(&bad)?;
    }
    let asset = directory.join(record["relativePath"].as_str().expect("attachment path"));
    let linked = directory.join("linked.bin");
    fs::hard_link(&asset, &linked)?;
    reject(&paths.source, &paths.managed)?;
    fs::remove_file(linked)?;
    assert_eq!(fs::read(asset)?, b"data");
    assert_eq!(fs::read(sentinel)?, b"data");
    assert_eq!(fingerprint(&mut File::open(&paths.source)?)?, original);
    assert_closed(&paths.source)?;
    assert_eq!(current.execute("note.get", json!({"id":marker}))?["title"], "keep current");
    assert_eq!(current.execute("status", json!({}))?["counts"]["notes"], 1);
    Ok(())
}

#[test]
fn managed_page_covers_are_copied_independently_on_isolated_import() -> Result<()> {
    let paths = Paths::new()?;
    let current = AexusStore::open(&paths.current)?;
    let mut source = AexusStore::open(&paths.source)?;
    let covers_dir = paths.source.parent().expect("source dir").join("Attachments").join("Covers");
    fs::create_dir_all(&covers_dir)?;
    let shared_ref = "Attachments/Covers/SHARED-COVER.png";
    let payload = b"\x89PNG\r\n\x1a\ncover-bytes";
    fs::write(covers_dir.join("SHARED-COVER.png"), payload)?;
    let p1 = source.execute("pages.create", json!({"title":"Cover One","coverStyle":shared_ref}))?;
    let p2 = source.execute("pages.create", json!({"title":"Cover Two","coverStyle":shared_ref}))?;
    let p3 = source.execute("pages.create", json!({"title":"Preset","coverStyle":"paper"}))?;
    drop(source);

    let pending = paths.pending(&current)?;
    let (mut imported, summary) = pending.commit();
    assert_eq!(summary["attachmentFiles"], 2);
    let private_root = PathBuf::from(summary["attachmentsPath"].as_str().expect("attachments path")).join("Covers");
    let c1 = imported.execute("pages.get", json!({"id":p1["id"]}))?["coverStyle"].as_str().unwrap().to_owned();
    let c2 = imported.execute("pages.get", json!({"id":p2["id"]}))?["coverStyle"].as_str().unwrap().to_owned();
    let c3 = imported.execute("pages.get", json!({"id":p3["id"]}))?["coverStyle"].as_str().unwrap().to_owned();
    assert_eq!(c3, "paper");
    assert_ne!(c1, c2);
    for cover in [&c1, &c2] {
        let leaf = cover.strip_prefix("Attachments/Covers/").expect("single-segment cover ref");
        assert!(!leaf.contains('/') && !leaf.contains('\\'));
        assert_eq!(fs::read(private_root.join(leaf))?, payload);
    }

    let bad = paths.source.with_file_name("bad-cover.sqlite");
    fs::copy(&paths.source, &bad)?;
    Connection::open(&bad)?.execute(
        "UPDATE block_pages SET cover_style='Attachments/Covers/../escape.png' WHERE id=?1",
        [p1["id"].as_str().unwrap()],
    )?;
    let isolated_err = paths.managed.join("reject-check");
    fs::create_dir(&isolated_err)?;
    assert!(current.import_isolated(&bad, &isolated_err).is_err());
    assert!(fs::read_dir(&isolated_err)?.next().is_none());
    Ok(())
}

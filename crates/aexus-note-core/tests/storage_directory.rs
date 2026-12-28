use std::fs;
use aexus_note_core::{AexusStore, MANAGED_DATABASE_FILENAME};
use serde_json::json;
use tempfile::TempDir;

#[test]
fn custom_storage_dir_open_inspect_migrate_and_cleanup() {
    let dir_a = TempDir::new().unwrap();
    let dir_b = TempDir::new().unwrap();

    // 1. Inspect empty directory
    let empty_info = AexusStore::inspect_storage_dir(dir_a.path()).unwrap();
    assert!(!empty_info.has_existing_database);
    assert_eq!(empty_info.existing_note_count, None);
    assert!(empty_info.writable);

    // 2. Open custom directory, create notes & attachments (including nested Covers/)
    let mut store_a = AexusStore::open_managed_custom_dir(dir_a.path()).unwrap();
    let note = store_a
        .execute("note.create", json!({ "title": "Migration Test Note", "body": "Hello from A" }))
        .unwrap();
    let note_id = note["id"].as_str().unwrap().to_owned();

    // Create an attachment + nested Covers file
    let att_dir = dir_a.path().join("Attachments");
    let covers_dir = att_dir.join("Covers");
    fs::create_dir_all(&covers_dir).unwrap();
    fs::write(att_dir.join("sample.bin"), b"binary-payload-123").unwrap();
    fs::write(covers_dir.join("cover.png"), b"\x89PNG\r\n\x1a\nfake").unwrap();

    let stats_a = store_a.storage_stats();
    assert!(stats_a.database_bytes > 0);
    assert_eq!(stats_a.attachment_files, 2);

    // 3. Drop-without-commit rolls back cleanly and preserves unrelated user files
    fs::write(dir_b.path().join("keep-me.txt"), b"user-file").unwrap();
    {
        let pending = store_a.prepare_storage_migration(dir_b.path()).unwrap();
        assert_eq!(pending.attachment_files(), 2);
        assert!(pending.note_count() >= 1);
        assert!(dir_b.path().join(MANAGED_DATABASE_FILENAME).exists());
        // drop without commit!
    }
    assert!(!dir_b.path().join(MANAGED_DATABASE_FILENAME).exists());
    assert!(!dir_b.path().join("Attachments").exists());
    assert_eq!(fs::read(dir_b.path().join("keep-me.txt")).unwrap(), b"user-file");

    // 4. Commit migration into dir_b
    let pending = store_a.prepare_storage_migration(dir_b.path()).unwrap();
    let (mut store_b, summary) = pending.commit();
    assert_eq!(summary["migrated"], true);
    assert_eq!(summary["attachmentFiles"], 2);

    let fetched = store_b.execute("note.get", json!({ "id": note_id })).unwrap();
    assert_eq!(fetched["title"], "Migration Test Note");
    assert_eq!(
        fs::read(dir_b.path().join("Attachments").join("sample.bin")).unwrap(),
        b"binary-payload-123"
    );
    assert_eq!(
        fs::read(dir_b.path().join("Attachments").join("Covers").join("cover.png")).unwrap(),
        b"\x89PNG\r\n\x1a\nfake"
    );

    // 5. Inspect dir_b now detects existing compatible database and refuses blind overwrite
    let populated_info = AexusStore::inspect_storage_dir(dir_b.path()).unwrap();
    assert!(populated_info.has_existing_database);
    assert!(populated_info.existing_note_count.unwrap() >= 1);
    assert_eq!(populated_info.existing_attachment_files, 2);
    assert!(populated_info.has_other_files); // keep-me.txt
    assert!(store_a.prepare_storage_migration(dir_b.path()).is_err());

    // 6. Drop old store handle and clean up old source files without removing dir_a or unrelated files
    fs::write(dir_a.path().join("unrelated.txt"), b"stay").unwrap();
    let prev_db = store_a.path().to_path_buf();
    drop(store_a);
    AexusStore::cleanup_migrated_source(&prev_db).unwrap();
    assert!(!dir_a.path().join(MANAGED_DATABASE_FILENAME).exists());
    assert!(!dir_a.path().join("Attachments").exists());
    assert_eq!(fs::read(dir_a.path().join("unrelated.txt")).unwrap(), b"stay");

    // 7. Reopening dir_b via open_managed_custom_dir works seamlessly
    drop(store_b);
    let mut reopened = AexusStore::open_managed_custom_dir(dir_b.path()).unwrap();
    let fetched2 = reopened.execute("note.get", json!({ "id": note_id })).unwrap();
    assert_eq!(fetched2["title"], "Migration Test Note");
}

#[test]
fn custom_storage_dir_rejects_same_dir_overlap_and_corrupt_sqlite() {
    let dir_a = TempDir::new().unwrap();
    let store_a = AexusStore::open_managed_custom_dir(dir_a.path()).unwrap();

    // Same directory rejected
    assert!(store_a.prepare_storage_migration(dir_a.path()).is_err());

    // Subdirectory inside Attachments rejected
    let inside_att = dir_a.path().join("Attachments").join("nested");
    fs::create_dir_all(&inside_att).unwrap();
    assert!(store_a.prepare_storage_migration(&inside_att).is_err());

    // Non-Aexus file named aexus_notes.sqlite rejected by inspect_storage_dir
    let dir_bad = TempDir::new().unwrap();
    fs::write(dir_bad.path().join(MANAGED_DATABASE_FILENAME), b"not a sqlite file").unwrap();
    assert!(AexusStore::inspect_storage_dir(dir_bad.path()).is_err());
}

#[cfg(unix)]
#[test]
fn custom_storage_dir_rejects_symlink_target() {
    use std::os::unix::fs::symlink;
    let real_dir = TempDir::new().unwrap();
    let link_parent = TempDir::new().unwrap();
    let link_path = link_parent.path().join("linked-dir");
    symlink(real_dir.path(), &link_path).unwrap();

    assert!(AexusStore::inspect_storage_dir(&link_path).is_err());
    assert!(AexusStore::open_managed_custom_dir(&link_path).is_err());
}

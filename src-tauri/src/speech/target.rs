use std::{fs, path::Path, time::SystemTime};

use serde_json::{json, Value};

use super::contracts::{SpeechError, SpeechTarget};

#[derive(Clone, PartialEq)]
enum SavedOwner {
    Note,
    Pad(String),
    Map(String),
}

#[derive(Clone, PartialEq)]
pub(super) struct AttachmentIdentity {
    #[cfg(target_os = "macos")]
    pub(super) original: super::apple_file::FileIdentity,
    #[cfg(target_os = "windows")]
    pub(super) original: super::windows_file::FileIdentity,
    owner: SavedOwner,
    owner_created_at: f64,
    relative_path: String,
    created_at: f64,
    byte_size: u64,
    modified: Option<SystemTime>,
}

fn unavailable() -> SpeechError {
    SpeechError::new("targetUnavailable", "The saved audio is no longer available in this note session.")
}

fn same_id(value: &Value, expected: &str) -> bool {
    value.as_str().is_some_and(|value| value.eq_ignore_ascii_case(expected))
}

fn nonempty(value: &Value) -> Result<&str, SpeechError> {
    value.as_str().filter(|text| !text.trim().is_empty()).ok_or_else(unavailable)
}

// The core resolves the unique owner from its authorized attachment record.
// Pin the container across all results, even if a detached ID is later reused.
fn saved_owner(note: &Value, target: &SpeechTarget) -> Result<SavedOwner, SpeechError> {
    if !same_id(&note["id"], &target.note_id)
        || note["isDeleted"].as_bool() == Some(true)
        || note["isRedacted"].as_bool() == Some(true)
        || (note["isLocked"].as_bool() == Some(true) && note["isUnlocked"].as_bool() != Some(true))
    {
        return Err(unavailable());
    }
    match (note.get("diagramId"), note.get("mapId")) {
        (Some(id), None) => Ok(SavedOwner::Pad(nonempty(id)?.to_owned())),
        (None, Some(id)) => Ok(SavedOwner::Map(nonempty(id)?.to_owned())),
        (None, None) if note["isDeleted"].as_bool() == Some(false) && note["isLocked"].is_boolean() => {
            Ok(SavedOwner::Note)
        }
        _ => Err(unavailable()),
    }
}

fn require_audio_segment(note: &Value, target: &SpeechTarget) -> Result<(), SpeechError> {
    let segments = note["document"]["segments"].as_array().ok_or_else(unavailable)?;
    let mut matches = segments.iter().map(|segment| &segment["audio"])
        .filter(|audio| same_id(&audio["id"], &target.segment_id));
    let audio = matches.next().ok_or_else(unavailable)?;
    if matches.next().is_some() || !same_id(&audio["attachmentId"], &target.attachment_id) {
        return Err(unavailable());
    }
    Ok(())
}

/// The caller keeps the core mutex through validation and any following result emission.
pub(super) fn validate(
    store: &mut aexus_note_core::AexusStore,
    target: &SpeechTarget,
) -> Result<AttachmentIdentity, SpeechError> {
    let attachment = store.execute("attachment.get", json!({ "id": target.attachment_id }))
        .map_err(|_| unavailable())?;
    if !same_id(&attachment["id"], &target.attachment_id)
        || !same_id(&attachment["noteId"], &target.note_id)
        || attachment["kind"].as_str() != Some("audio")
    {
        return Err(unavailable());
    }

    // attachment.source authorizes the record again and returns its full owner
    // document. Never probe other stores after an access error or accept a path
    // or owning diagram/map identifier from the caller.
    let note = store.execute("attachment.source", json!({ "id": target.attachment_id }))
        .map_err(|_| unavailable())?;
    let owner = saved_owner(&note, target)?;
    require_audio_segment(&note, target)?;

    let path = Path::new(nonempty(&attachment["path"])?);
    if !path.is_absolute() {
        return Err(unavailable());
    }
    let metadata = fs::metadata(path).map_err(|_| unavailable())?;
    let byte_size = attachment["byteSize"].as_u64().ok_or_else(unavailable)?;
    if !metadata.is_file() || byte_size == 0 || metadata.len() != byte_size {
        return Err(unavailable());
    }
    Ok(AttachmentIdentity {
        #[cfg(target_os = "macos")]
        original: super::apple_file::FileIdentity::new(path, &metadata),
        #[cfg(target_os = "windows")]
        original: super::windows_file::FileIdentity::new(path, &metadata)?,
        owner,
        owner_created_at: note["createdAt"].as_f64().ok_or_else(unavailable)?,
        relative_path: nonempty(&attachment["relativePath"])?.to_owned(),
        created_at: attachment["createdAt"].as_f64().ok_or_else(unavailable)?,
        byte_size,
        modified: metadata.modified().ok(),
    })
}

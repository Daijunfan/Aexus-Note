use std::{fs::File, io::{Read, Seek, SeekFrom, Write}};

use super::contracts::{SpeechError, MAX_AUDIO_BYTES, SAMPLE_RATE};

pub(super) fn validate(file: &mut File, total_bytes: u64) -> Result<f64, SpeechError> {
    let invalid = || SpeechError::new(
        "invalidAudio", "Transcription requires canonical mono 16 kHz PCM16 WAV audio.",
    );
    if !(46..=MAX_AUDIO_BYTES).contains(&total_bytes) || !(total_bytes - 44).is_multiple_of(2) {
        return Err(invalid());
    }
    file.flush().map_err(SpeechError::io)?;
    file.seek(SeekFrom::Start(0)).map_err(SpeechError::io)?;
    let mut header = [0_u8; 44];
    file.read_exact(&mut header).map_err(SpeechError::io)?;
    let word = |offset| u16::from_le_bytes([header[offset], header[offset + 1]]);
    let dword = |offset| u32::from_le_bytes([
        header[offset], header[offset + 1], header[offset + 2], header[offset + 3],
    ]);
    if &header[..4] != b"RIFF" || &header[8..12] != b"WAVE"
        || &header[12..16] != b"fmt " || &header[36..40] != b"data"
        || u64::from(dword(4)) + 8 != total_bytes || dword(16) != 16
        || word(20) != 1 || word(22) != 1 || dword(24) != SAMPLE_RATE
        || dword(28) != SAMPLE_RATE * 2 || word(32) != 2 || word(34) != 16
        || u64::from(dword(40)) + 44 != total_bytes
        || file.metadata().map_err(SpeechError::io)?.len() != total_bytes
    {
        return Err(invalid());
    }
    Ok((total_bytes - 44) as f64 / f64::from(SAMPLE_RATE * 2))
}

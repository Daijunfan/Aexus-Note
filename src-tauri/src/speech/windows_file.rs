//! Decode a core-authorized saved recording one packet at a time. SAPI sees
//! only the completed private WAV, never a caller path or a capture device.

#[path = "windows_pcm.rs"]
mod pcm;

use std::{
    fs::{File, Metadata},
    io::{ErrorKind, Read, Seek},
    panic::{catch_unwind, AssertUnwindSafe},
    path::{Path, PathBuf},
    sync::Arc,
    time::{Duration, Instant, SystemTime},
};

use same_file::Handle;
use symphonia::core::{
    codecs::{Decoder, DecoderOptions, CODEC_TYPE_OPUS},
    errors::Error as MediaError,
    formats::{FormatOptions, FormatReader},
    io::MediaSourceStream,
    meta::{Limit, MetadataOptions},
    probe::Hint,
};

use super::{contracts::SpeechError, job::Worker};

pub(super) const FORMATS: &[&str] = &[
    "m4a", "mp4", "aac", "wav", "mp3", "flac", "aiff", "caf", "ogg", "webm",
];

fn changed() -> SpeechError {
    SpeechError::new("targetUnavailable", "The saved recording changed during transcription.")
}

fn unsupported() -> SpeechError {
    SpeechError::new("savedFileUnsupported", "This recording requires WebView PCM conversion.")
}

fn invalid(reason: impl std::fmt::Display) -> SpeechError {
    SpeechError::new("invalidAudio", format!("The saved recording could not be decoded: {reason}"))
}

fn probe_error(error: MediaError) -> SpeechError {
    match error {
        MediaError::Unsupported(_) => unsupported(),
        other => invalid(other),
    }
}

fn guarded<T>(action: impl FnOnce() -> Result<T, SpeechError>) -> Result<T, SpeechError> {
    catch_unwind(AssertUnwindSafe(action)).map_err(|_| invalid("the decoder rejected this stream"))?
}

#[derive(Clone, PartialEq)]
pub(super) struct FileIdentity {
    // Keep both handles alive during equality checks. A closed Windows file ID
    // can be reused. Owner, path, length and timestamps are checked as well.
    handle: Arc<Handle>,
    path: PathBuf,
    length: u64,
    modified: Option<SystemTime>,
}

impl FileIdentity {
    pub(super) fn new(path: &Path, metadata: &Metadata) -> Result<Self, SpeechError> {
        let file = File::open(path).map_err(|_| changed())?;
        let handle = Handle::from_file(file).map_err(|_| changed())?;
        let identity = Self {
            handle: Arc::new(handle), path: path.to_owned(),
            length: metadata.len(), modified: metadata.modified().ok(),
        };
        identity.verify()?;
        Ok(identity)
    }

    fn verify(&self) -> Result<(), SpeechError> {
        let metadata = self.handle.as_file().metadata().map_err(|_| changed())?;
        if !metadata.is_file() || metadata.len() != self.length || metadata.modified().ok() != self.modified {
            return Err(changed());
        }
        Ok(())
    }

    pub(super) fn open(&self) -> Result<Original, SpeechError> {
        self.verify()?;
        // Duplicate the handle, never reopen by name for decoding.
        let file = self.handle.as_file().try_clone().map_err(|_| changed())?;
        let original = guarded(|| Original::probe(file, &self.path, self.length))?;
        self.verify()?;
        Ok(original)
    }
}

pub(super) struct Original {
    format: Box<dyn FormatReader>,
    decoder: Box<dyn Decoder>,
    track: u32,
    // Only trust exact container durations. ADTS and unindexed MP3 lengths can
    // be bitrate estimates and are unsuitable for rejecting a valid recording.
    expected_ticks: Option<(u64, u32, u32)>,
}

impl Original {
    fn probe(mut file: File, path: &Path, length: u64) -> Result<Self, SpeechError> {
        let mut prefix = [0_u8; 8192];
        let count = length.min(prefix.len() as u64) as usize;
        let prefix = &mut prefix[..count];
        file.read_exact(prefix).map_err(|_| changed())?;
        file.rewind().map_err(|_| changed())?;
        let header = prefix.get(..12).ok_or_else(|| invalid("incomplete container header"))?;
        // WebView2 can produce live WebM without a seek index. Route its
        // Opus track before a demuxer can reject the unfinished index.
        if (header.starts_with(b"OggS") || header.starts_with(&[0x1a, 0x45, 0xdf, 0xa3]))
            && (prefix.windows(8).any(|tag| tag == b"OpusHead")
                || prefix.windows(6).any(|tag| tag == b"A_OPUS"))
        {
            return Err(unsupported());
        }
        let riff = header.starts_with(b"RIFF") && &header[8..] == b"WAVE";
        if riff {
            let size = u32::from_le_bytes([header[4], header[5], header[6], header[7]]);
            if size != u32::MAX && u64::from(size) + 8 > length {
                return Err(invalid("truncated RIFF recording"));
            }
        } else if header.starts_with(b"FORM") {
            let size = u32::from_be_bytes([header[4], header[5], header[6], header[7]]);
            if u64::from(size) + 8 > length {
                return Err(invalid("truncated AIFF recording"));
            }
        }
        let mut hint = Hint::new();
        if let Some(extension) = path.extension().and_then(|value| value.to_str()) {
            hint.with_extension(extension);
        }
        let stream = MediaSourceStream::new(Box::new(file), Default::default());
        let options = FormatOptions { enable_gapless: true, ..FormatOptions::default() };
        // Speech needs no artwork. Keep optional tag and cover allocations small.
        let metadata = MetadataOptions {
            limit_metadata_bytes: Limit::Maximum(64 * 1024), limit_visual_bytes: Limit::Maximum(0),
        };
        let format = symphonia::default::get_probe()
            .format(&hint, stream, &options, &metadata).map_err(probe_error)?.format;
        let codecs = symphonia::default::get_codecs();
        let track = format.default_track()
            .filter(|track| codecs.get_codec(track.codec_params.codec).is_some()
                || track.codec_params.codec == CODEC_TYPE_OPUS)
            .or_else(|| format.tracks().iter().find(|track| codecs.get_codec(track.codec_params.codec).is_some()))
            .ok_or_else(unsupported)?;
        let params = &track.codec_params;
        if params.codec == CODEC_TYPE_OPUS { return Err(unsupported()); }
        let decoder = codecs.make(params, &DecoderOptions { verify: true }).map_err(probe_error)?;
        let exact = riff || &header[4..8] == b"ftyp" || header.starts_with(b"fLaC")
            || header.starts_with(b"FORM") || params.delay.is_some();
        let expected_ticks = params.n_frames.zip(params.time_base).filter(|(frames, base)| {
            exact && *frames != 0 && *frames != u64::MAX && *frames != u64::from(u32::MAX)
                && base.numer != 0 && base.denom != 0
        }).map(|(frames, base)| (frames, base.numer, base.denom));
        Ok(Self { track: track.id, format, decoder, expected_ticks })
    }

    pub(super) fn stage(mut self, worker: &Worker, path: &Path) -> Result<f64, SpeechError> {
        worker.revalidate()?;
        let duration = guarded(|| self.decode(worker, path))?;
        worker.job.identity.original.verify()?;
        worker.revalidate()?;
        Ok(duration)
    }

    fn decode(&mut self, worker: &Worker, path: &Path) -> Result<f64, SpeechError> {
        let mut converter = None;
        let mut frames = 0_u64;
        let mut rate = 0_u32;
        let mut checked = Instant::now();
        loop {
            if worker.job.is_cancelled() { return Err(SpeechError::cancelled()); }
            if checked.elapsed() >= Duration::from_secs(1) {
                worker.revalidate()?;
                checked = Instant::now();
            }
            let packet = match self.format.next_packet() {
                Ok(packet) => packet,
                // Symphonia signals normal demux EOF this way. A decoder EOF is
                // always an error. Verify declared sample counts before publishing.
                Err(MediaError::IoError(error)) if error.kind() == ErrorKind::UnexpectedEof => break,
                Err(error) => return Err(invalid(error)),
            };
            if packet.track_id() != self.track { continue; }
            let decoded = self.decoder.decode(&packet).map_err(invalid)?;
            if decoded.frames() == 0 { continue; }
            if converter.is_none() {
                rate = decoded.spec().rate;
                converter = Some(pcm::Converter::new(*decoded.spec(), path)?);
            }
            frames = frames.checked_add(decoded.frames() as u64)
                .ok_or_else(|| invalid("sample count overflow"))?;
            converter.as_mut().ok_or_else(|| invalid("missing converter"))?.packet(decoded, worker)?;
        }
        if self.decoder.finalize().verify_ok == Some(false) {
            return Err(invalid("recording checksum failed"));
        }
        if let Some((ticks, numerator, denominator)) = self.expected_ticks {
            let expected = u128::from(ticks) * u128::from(numerator) * u128::from(rate)
                / u128::from(denominator);
            if u128::from(frames) + 1 < expected {
                return Err(invalid("the recording ended before its declared duration"));
            }
        }
        converter.ok_or_else(|| invalid("no audio frames"))?.finish(worker)
    }
}

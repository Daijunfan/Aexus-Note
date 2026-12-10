//! Read audio sample duration without opening an output device.
use std::{fs::File, path::Path};

use symphonia::core::{
    codecs::DecoderOptions, errors::Error as MediaError, formats::FormatOptions,
    io::MediaSourceStream, meta::MetadataOptions, probe::Hint,
};

use crate::{Error, Result};

fn media_error(error: MediaError) -> Error {
    Error::Message(format!("The audio file cannot be decoded: {error}"))
}

/// Count decoded audio frames; decoder-supported gapless trims are already applied.
/// The stream is processed one packet at a time and never played or retained.
pub(crate) fn read(path: &Path) -> Result<f64> {
    let mut hint = Hint::new();
    if let Some(extension) = path.extension().and_then(|value| value.to_str()) {
        hint.with_extension(extension);
    }
    let stream = MediaSourceStream::new(Box::new(File::open(path)?), Default::default());
    let options = FormatOptions { enable_gapless: true, ..FormatOptions::default() };
    let probed = symphonia::default::get_probe()
        .format(&hint, stream, &options, &MetadataOptions::default()).map_err(media_error)?;
    let mut format = probed.format;
    let select = |track:&symphonia::core::formats::Track| {
        symphonia::default::get_codecs().make(&track.codec_params,&DecoderOptions::default())
            .ok().map(|decoder|(track.id,decoder))
    };
    let (track_id,mut decoder)=format.default_track().and_then(select)
        .or_else(||format.tracks().iter().find_map(select))
        .ok_or_else(||Error::Message("The file has no decodable audio track".into()))?;
    let mut sample_rate = 0_u32;
    let mut frames = 0_u64;
    let mut prior_duration = 0.0_f64;
    loop {
        let packet = match format.next_packet() {
            Ok(packet) => packet,
            Err(MediaError::IoError(error)) if error.kind() == std::io::ErrorKind::UnexpectedEof => break,
            Err(error) => return Err(media_error(error)),
        };
        if packet.track_id() != track_id { continue; }
        let decoded = decoder.decode(&packet).map_err(media_error)?;
        let rate = decoded.spec().rate;
        if rate == 0 { return Err(Error::Message("The audio file has an invalid sample rate".into())); }
        if sample_rate != 0 && sample_rate != rate {
            prior_duration += frames as f64 / f64::from(sample_rate);
            frames = 0;
        }
        sample_rate = rate;
        let count = u64::try_from(decoded.frames())
            .map_err(|_| Error::Message("Audio frame count exceeds the supported range".into()))?;
        frames = frames.checked_add(count)
            .ok_or_else(|| Error::Message("Audio frame count exceeds the supported range".into()))?;
    }
    let duration = if sample_rate == 0 { 0.0 } else {
        prior_duration + frames as f64 / f64::from(sample_rate)
    };
    if !duration.is_finite() || duration <= 0.0 {
        return Err(Error::Message("The audio file has no readable duration".into()));
    }
    Ok(duration)
}

use std::{os::windows::ffi::OsStrExt, path::Path, time::{Duration, Instant}};

use windows::{
    core::{PCWSTR, PWSTR, HRESULT},
    Win32::{
        Media::Speech::{
            ISpRecoContext, ISpRecoGrammar, ISpRecognizer, ISpStream,
            SpInprocRecognizer, SpStream, SPEI_END_SR_STREAM, SPEI_HYPOTHESIS,
            SPEI_RECOGNITION, SPEI_RESERVED1, SPEI_RESERVED2, SPEVENT,
            SPFM_OPEN_READONLY, SPLO_STATIC, SPRS_ACTIVE, SPRS_INACTIVE,
            SPRST_ACTIVE_ALWAYS, SPRST_INACTIVE, SPRST_INACTIVE_WITH_PURGE,
            SPAF_CONSUME_LEADING_SPACES, SPAF_ONE_TRAILING_SPACE, SPAF_TWO_TRAILING_SPACES,
        },
        System::Com::{CoCreateInstance, CLSCTX_INPROC_SERVER},
    },
};

use super::{contracts::{SpeechCapabilities, SpeechError}, job::Worker};
#[path = "windows_support.rs"]
mod support;
use support::{native_error, Apartment, ComString, Engine, Event};

struct Session {
    recognizer: ISpRecognizer,
    context: ISpRecoContext,
    grammar: ISpRecoGrammar,
    stream: Option<ISpStream>,
}

impl Drop for Session {
    fn drop(&mut self) {
        unsafe {
            let _ = self.grammar.SetDictationState(SPRS_INACTIVE);
            let _ = self.recognizer.SetRecoState(SPRST_INACTIVE_WITH_PURGE);
            if let Some(stream) = &self.stream { let _ = stream.Close(); }
        }
    }
}

fn session(engine: &Engine, path: Option<&Path>, locale: Option<&str>) -> Result<Session, SpeechError> {
    let recognizer: ISpRecognizer = unsafe {
        CoCreateInstance(&SpInprocRecognizer, None, CLSCTX_INPROC_SERVER)
    }.map_err(native_error)?;
    unsafe {
        recognizer.SetRecognizer(&engine.token).map_err(native_error)?;
        recognizer.SetRecoState(SPRST_INACTIVE).map_err(native_error)?;
    }
    let stream = if let Some(path) = path {
        let stream: ISpStream = unsafe { CoCreateInstance(&SpStream, None, CLSCTX_INPROC_SERVER) }.map_err(native_error)?;
        let path: Vec<_> = path.as_os_str().encode_wide().chain(Some(0)).collect();
        // With read-only WAV input, null format pointers make SAPI read the RIFF format.
        unsafe {
            stream.BindToFile(PCWSTR(path.as_ptr()), SPFM_OPEN_READONLY, None, None, 0).map_err(native_error)?;
            recognizer.SetInput(&stream, true).map_err(native_error)?;
        }
        Some(stream)
    } else {
        // Capability probes never activate a grammar or attach the default microphone.
        None
    };
    let context = unsafe { recognizer.CreateRecoContext() }.map_err(native_error)?;
    let grammar = unsafe { context.CreateGrammar(1) }.map_err(native_error)?;
    let session = Session { recognizer, context, grammar, stream };
    let language = locale.and_then(support::locale_id)
        .or_else(|| engine.language_ids.first().copied()).ok_or_else(|| SpeechError::new(
            "unsupportedLocale", "The speech engine does not declare a recognition language.",
        ))?;
    unsafe {
        session.grammar.ResetGrammar((language & 0xffff) as u16).map_err(native_error)?;
        session.grammar.LoadDictation(PCWSTR::null(), SPLO_STATIC).map_err(native_error)?;
    }
    Ok(session)
}

fn candidates<'a>(engines: &'a [Engine], locale: Option<&str>) -> Result<Vec<&'a Engine>, SpeechError> {
    if engines.is_empty() {
        return Err(SpeechError::new("noEngine", "No SAPI speech recognition engine is installed."));
    }
    if let Some(locale) = locale {
        let id = support::locale_id(locale).ok_or_else(|| SpeechError::new("unsupportedLocale", "Windows does not recognize this locale."))?;
        let matches: Vec<_> = engines.iter().filter(|engine| engine.language_ids.iter().any(|value| value & 0xffff == id)).collect();
        if matches.is_empty() {
            return Err(SpeechError::new("unsupportedLocale", "No installed SAPI recognition engine supports this locale."));
        }
        Ok(matches)
    } else {
        Ok(engines.iter().collect())
    }
}

pub(super) fn capabilities(locale: Option<&str>) -> Result<SpeechCapabilities, SpeechError> {
    let mut capability = SpeechCapabilities::new("sapi");
    capability.saved_file_formats = super::windows_file::FORMATS;
    capability.authorization = "notRequired";
    capability.network_policy = "engineDefault";
    let _apartment = Apartment::enter()?;
    let engines = match support::engines() {
        Ok(engines) => engines,
        Err(_) => { capability.availability = "noEngine"; return Ok(capability); }
    };
    capability.locales = engines.iter().flat_map(|engine| engine.locales.clone()).collect();
    capability.locales.sort();
    capability.locales.dedup();
    let candidates = match candidates(&engines, locale) {
        Ok(candidates) => candidates,
        Err(error) => { capability.availability = error.code; return Ok(capability); }
    };
    for engine in candidates {
        if session(engine, None, locale).is_ok() {
            capability.available = true;
            capability.availability = "available";
            capability.locale = locale.and_then(support::locale_id).and_then(support::locale_name)
                .or_else(|| engine.locales.first().cloned());
            return Ok(capability);
        }
    }
    capability.availability = "noEngine";
    Ok(capability)
}

fn phrase(event: &Event) -> Result<(String, u8), SpeechError> {
    let phrase = event.phrase()?;
    let mut text = PWSTR::null();
    let mut attributes = 0;
    let result = unsafe { phrase.GetText(0, u32::MAX, true, &mut text, Some(&mut attributes)) };
    let text = ComString(text); // Free even if a failing engine allocated an output.
    result.map_err(native_error)?;
    Ok((text.text()?, attributes))
}

fn combine(prefix: &str, phrase: &str, attributes: u8) -> String {
    let prefix = if i32::from(attributes) & SPAF_CONSUME_LEADING_SPACES.0 != 0 {
        prefix.trim_end()
    } else { prefix };
    let mut text = String::with_capacity(prefix.len() + phrase.len() + 2);
    text.push_str(prefix);
    text.push_str(phrase);
    if i32::from(attributes) & SPAF_TWO_TRAILING_SPACES.0 != 0 { text.push_str("  "); }
    else if i32::from(attributes) & SPAF_ONE_TRAILING_SPACE.0 != 0 { text.push(' '); }
    text
}

fn recognize(worker: &Worker, session: &Session, duration: f64) -> Result<String, SpeechError> {
    // SAPI SPFEI(event) includes its two mandatory flag-check bits.
    let interest = (1_u64 << SPEI_RESERVED1.0) | (1_u64 << SPEI_RESERVED2.0)
        | (1_u64 << SPEI_END_SR_STREAM.0) | (1_u64 << SPEI_RECOGNITION.0) | (1_u64 << SPEI_HYPOTHESIS.0);
    unsafe {
        session.context.SetInterest(interest, interest).map_err(native_error)?;
        session.context.SetNotifyWin32Event().map_err(native_error)?;
        session.grammar.SetDictationState(SPRS_ACTIVE).map_err(native_error)?;
        session.recognizer.SetRecoState(SPRST_ACTIVE_ALWAYS).map_err(native_error)?;
    }
    let deadline = Instant::now() + Duration::from_secs_f64(duration + 120.0);
    let mut committed = String::new();
    loop {
        worker.check()?;
        if Instant::now() >= deadline {
            return Err(SpeechError::new("recognitionTimeout", "The Windows speech engine did not finish the audio."));
        }
        // S_FALSE is the normal timeout and maps to Ok; other failures are preserved.
        unsafe { session.context.WaitForNotifyEvent(200) }.map_err(native_error)?;
        loop {
            worker.check()?;
            let mut raw = SPEVENT::default();
            let mut fetched = 0;
            let result = unsafe { session.context.GetEvents(1, &mut raw, &mut fetched) };
            let event = Event(raw);
            result.map_err(native_error)?;
            if fetched == 0 { break; }
            if event.id() == SPEI_END_SR_STREAM.0 {
                // The lParam here is HRESULT, never a COM or heap allocation.
                HRESULT(event.0.lParam.0 as i32).ok().map_err(native_error)?;
                let text = committed.trim_end().to_owned();
                if text.is_empty() {
                    return Err(SpeechError::new("noSpeech", "No speech was recognized in this recording."));
                }
                return Ok(text);
            }
            if event.id() == SPEI_RECOGNITION.0 || event.id() == SPEI_HYPOTHESIS.0 {
                let (text, attributes) = phrase(&event)?;
                let candidate = combine(&committed, &text, attributes);
                worker.text(candidate.trim_end().to_owned(), false)?;
                if event.id() == SPEI_RECOGNITION.0 { committed = candidate; }
            }
        }
    }
}

pub(super) fn transcribe(
    worker: &Worker, path: &Path, duration: f64, locale: Option<&str>,
) -> Result<String, SpeechError> {
    worker.check()?;
    let _apartment = Apartment::enter()?;
    let engines = support::engines()?;
    let candidates = candidates(&engines, locale)?;
    let mut failure = SpeechError::new("noEngine", "No installed SAPI engine can load dictation.");
    for engine in candidates {
        worker.check()?;
        match session(engine, Some(path), locale) {
            Ok(session) => return recognize(worker, &session, duration),
            Err(error) => failure = error,
        }
    }
    Err(failure)
}

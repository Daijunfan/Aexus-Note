use std::{
    path::Path,
    sync::{mpsc, Arc, Condvar, Mutex},
    time::{Duration, Instant},
};

use block2::RcBlock;
use objc2::{rc::{autoreleasepool, Retained}, AnyThread};
use objc2_foundation::{NSBundle, NSError, NSLocale, NSString, NSURL};
use objc2_speech::{
    SFSpeechRecognitionResult, SFSpeechRecognitionTask, SFSpeechRecognizer,
    SFSpeechRecognizerAuthorizationStatus as Authorization, SFSpeechURLRecognitionRequest,
};

use super::{contracts::{SpeechCapabilities, SpeechError}, job::Worker};

fn usage_description_present() -> bool {
    NSBundle::mainBundle().objectForInfoDictionaryKey(&NSString::from_str("NSSpeechRecognitionUsageDescription"))
        .is_some_and(|value| value.downcast_ref::<NSString>().is_some_and(|text| text.length() > 0))
}

fn locales() -> Vec<String> {
    let supported = unsafe { SFSpeechRecognizer::supportedLocales() };
    let mut locales: Vec<_> = supported.allObjects().iter()
        .map(|locale| locale.localeIdentifier().to_string().replace('_', "-")).collect();
    locales.sort();
    locales.dedup();
    locales
}

fn recognizer(locale: Option<&str>, supported: &[String]) -> Result<Retained<SFSpeechRecognizer>, SpeechError> {
    let value = if let Some(locale) = locale {
        let actual = supported.iter().find(|value| value.eq_ignore_ascii_case(locale))
            .ok_or_else(|| SpeechError::new("unsupportedLocale", "Apple Speech does not support this locale."))?;
        let locale = NSLocale::localeWithLocaleIdentifier(&NSString::from_str(actual));
        unsafe { SFSpeechRecognizer::initWithLocale(SFSpeechRecognizer::alloc(), &locale) }
    } else {
        unsafe { SFSpeechRecognizer::init(SFSpeechRecognizer::alloc()) }
    };
    value.ok_or_else(|| SpeechError::new("unsupportedLocale", "Apple Speech has no recognizer for this locale."))
}

fn authorization_name(status: Authorization) -> &'static str {
    if status == Authorization::Authorized { "authorized" }
    else if status == Authorization::NotDetermined { "notDetermined" }
    else if status == Authorization::Denied { "denied" }
    else if status == Authorization::Restricted { "restricted" }
    else { "unavailable" }
}

pub(super) fn capabilities(locale: Option<&str>) -> Result<SpeechCapabilities, SpeechError> {
    autoreleasepool(|_| {
        let mut capability = SpeechCapabilities::new("appleSpeech");
        capability.saved_file_formats = super::apple_file::FORMATS;
        let status = unsafe { SFSpeechRecognizer::authorizationStatus() };
        capability.authorization = authorization_name(status);
        capability.locales = locales();
        capability.network_policy = "systemDefault";
        let configured = usage_description_present();
        capability.can_request_authorization = configured && status == Authorization::NotDetermined;
        let recognizer = match recognizer(locale, &capability.locales) {
            Ok(recognizer) => recognizer,
            Err(_) => {
                capability.availability = "unsupportedLocale";
                capability.can_request_authorization = false;
                return Ok(capability);
            }
        };
        capability.locale = Some(unsafe { recognizer.locale() }.localeIdentifier().to_string().replace('_', "-"));
        capability.on_device_available = Some(unsafe { recognizer.supportsOnDeviceRecognition() });
        capability.availability = if !configured { "misconfigured" }
            else if status == Authorization::NotDetermined { "authorizationRequired" }
            else if status != Authorization::Authorized { "notAuthorized" }
            else if unsafe { recognizer.isAvailable() } { "available" }
            else { "unavailable" };
        capability.available = capability.availability == "available";
        Ok(capability)
    })
}

fn authorize(worker: &Worker) -> Result<(), SpeechError> {
    worker.check()?;
    if !usage_description_present() {
        return Err(SpeechError::new("misconfigured", "This application is missing its Speech permission description."));
    }
    let mut status = unsafe { SFSpeechRecognizer::authorizationStatus() };
    if status == Authorization::NotDetermined {
        let (sender, receiver) = mpsc::sync_channel(1);
        let reply = RcBlock::new(move |status: Authorization| { let _ = sender.try_send(status); });
        // Only an explicit start reaches this method; capability queries never prompt.
        unsafe { SFSpeechRecognizer::requestAuthorization(&reply) };
        let deadline = Instant::now() + Duration::from_secs(120);
        loop {
            worker.check()?;
            if Instant::now() >= deadline {
                return Err(SpeechError::new("authorizationTimeout", "Speech permission has not been resolved."));
            }
            match receiver.recv_timeout(Duration::from_millis(200)) {
                Ok(value) => { status = value; break; }
                Err(mpsc::RecvTimeoutError::Timeout) => {}
                Err(mpsc::RecvTimeoutError::Disconnected) => {
                    return Err(SpeechError::new("unavailable", "The Speech permission request ended unexpectedly."));
                }
            }
        }
    }
    if status != Authorization::Authorized {
        return Err(SpeechError::new("notAuthorized", "Speech recognition is disabled in System Settings > Privacy & Security > Speech Recognition."));
    }
    worker.check()
}

#[derive(Default)]
struct Mailbox {
    // Keep the last nonempty candidate even when a terminal callback carries
    // only an error. Apple can also supply text and an error together.
    text: Option<String>,
    terminal: Option<Result<(), SpeechError>>,
}

struct Task(Retained<SFSpeechRecognitionTask>);

impl Drop for Task {
    fn drop(&mut self) {
        unsafe { self.0.cancel() };
    }
}

fn native_error(error: &NSError) -> SpeechError {
    // AudioRecorderView treats these Speech task codes as quiet cancellation.
    if matches!(error.code(), 216 | 301) {
        return SpeechError::cancelled();
    }
    SpeechError::new("recognitionFailed", format!(
        "{} ({} {})", error.localizedDescription(), error.domain(), error.code(),
    ))
}

pub(super) fn transcribe(
    worker: &Worker, path: &Path, duration: f64, locale: Option<&str>,
) -> Result<String, SpeechError> {
    autoreleasepool(|_| {
        authorize(worker)?;
        let recognizer = recognizer(locale, &locales())?;
        if !unsafe { recognizer.isAvailable() } {
            return Err(SpeechError::new("unavailable", "Apple Speech is temporarily unavailable for this locale."));
        }
        let path = path.to_str().ok_or_else(|| SpeechError::new("invalidAudio", "The staged audio path is invalid."))?;
        let url = NSURL::fileURLWithPath(&NSString::from_str(path));
        let request = unsafe { SFSpeechURLRecognitionRequest::initWithURL(SFSpeechURLRecognitionRequest::alloc(), &url) };
        unsafe { request.setShouldReportPartialResults(true) };
        // Preserve the original app's system-default network/on-device policy.
        let mailbox = Arc::new((Mutex::new(Mailbox::default()), Condvar::new()));
        let callback_mailbox = mailbox.clone();
        let callback = RcBlock::new(move |result: *mut SFSpeechRecognitionResult, error: *mut NSError| {
            // Both pointers are valid only for this callback. Copy their values
            // before returning to the framework's queue.
            let (text, terminal) = unsafe {
                let result = result.as_ref();
                let text = result.map(|value| value.bestTranscription().formattedString().to_string())
                    .filter(|value| !value.is_empty());
                let terminal = if let Some(error) = error.as_ref() {
                    Some(Err(native_error(error)))
                } else if result.is_some_and(|value| value.isFinal()) {
                    Some(Ok(()))
                } else {
                    None
                };
                (text, terminal)
            };
            if text.is_none() && terminal.is_none() { return; }
            let (lock, changed) = &*callback_mailbox;
            let Ok(mut mailbox) = lock.lock() else { return };
            if mailbox.terminal.is_some() { return; }
            if text.is_some() { mailbox.text = text; }
            mailbox.terminal = terminal;
            changed.notify_one();
        });
        worker.revalidate()?;
        let _task = Task(unsafe { recognizer.recognitionTaskWithRequest_resultHandler(&request, &callback) });
        let started = Instant::now();
        let mut progress = started;
        let mut last_text = None;
        loop {
            worker.check()?;
            // The original file has no imposed duration limit. Stop a task that
            // has ceased reporting progress. PCM keeps its measured time budget.
            if started.elapsed().as_secs_f64() >= duration + 120.0
                && progress.elapsed() >= Duration::from_secs(120)
            {
                return Err(SpeechError::new("recognitionTimeout", "The speech recognizer stopped reporting progress."));
            }
            let (lock, changed) = &*mailbox;
            let mut pending = lock.lock().map_err(|_| super::job::unavailable())?;
            if pending.text.is_none() && pending.terminal.is_none() {
                pending = changed.wait_timeout(pending, Duration::from_millis(200))
                    .map_err(|_| super::job::unavailable())?.0;
            }
            let update = std::mem::take(&mut *pending);
            drop(pending);
            match update.terminal {
                Some(Ok(())) => {
                    return update.text.or(last_text).filter(|text| !text.trim().is_empty())
                        .ok_or_else(|| SpeechError::new("noSpeech", "No speech was recognized in this recording."));
                }
                Some(Err(error)) => {
                    if let Some(text) = update.text { worker.text(text, false)?; }
                    return Err(error);
                }
                None => {
                    if let Some(text) = update.text {
                        worker.text(text.clone(), false)?;
                        last_text = Some(text);
                        progress = Instant::now();
                    }
                }
            }
        }
    })
}

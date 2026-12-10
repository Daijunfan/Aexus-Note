//! Capture the real, hidden WKWebView on the main thread.
use std::sync::mpsc;

use block2::RcBlock;
use objc2::MainThreadMarker;
use objc2_app_kit::{NSBitmapImageFileType, NSBitmapImageRep, NSImage};
use objc2_foundation::{NSDictionary, NSError};
use objc2_web_kit::WKWebView;
use tauri::webview::PlatformWebview;

use super::{failure, Capture};

fn png(image: &NSImage) -> Capture {
    let tiff = image.TIFFRepresentation()
        .ok_or_else(|| failure("snapshot-image", "WebKit returned no bitmap representation."))?;
    let bitmap = NSBitmapImageRep::imageRepWithData(&tiff)
        .ok_or_else(|| failure("snapshot-bitmap", "AppKit could not decode the native bitmap."))?;
    // An empty, correctly typed dictionary requests the default lossless PNG encoder.
    let data = unsafe {
        bitmap.representationUsingType_properties(NSBitmapImageFileType::PNG, &NSDictionary::new())
    }.ok_or_else(|| failure("snapshot-png", "AppKit could not encode the snapshot."))?;
    Ok(data.to_vec())
}

pub(super) fn capture(native: PlatformWebview, sender: mpsc::Sender<Capture>) {
    if MainThreadMarker::new().is_none() {
        let _ = sender.send(Err(failure("snapshot-thread", "WebKit requires the main thread.")));
        return;
    }
    // Tauri keeps the WKWebView alive during this with_webview callback.
    let Some(view) = (unsafe { (native.inner() as *const WKWebView).as_ref() }) else {
        let _ = sender.send(Err(failure("snapshot-view", "The native webview is unavailable.")));
        return;
    };
    let callback = RcBlock::new(move |image: *mut NSImage, error: *mut NSError| {
        // Borrow the callback objects only for the callback's lifetime. Only
        // owned bytes or a serialized error cross the thread boundary.
        let result = unsafe {
            if let Some(error) = error.as_ref() {
                Err(failure("snapshot-webkit", &*error.localizedDescription()))
            } else if let Some(image) = image.as_ref() {
                png(image)
            } else {
                Err(failure("snapshot-webkit", "WebKit returned neither an image nor an error."))
            }
        };
        let _ = sender.send(result);
    });
    // nil configuration captures the actual viewport at its native scale.
    // WebKit copies the block; no changes to content, focus or visibility.
    unsafe { view.takeSnapshotWithConfiguration_completionHandler(None, &callback) };
}

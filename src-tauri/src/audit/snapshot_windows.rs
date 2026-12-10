//! A real WebView2 preview on the host STA. Never show or focus the window.
use std::sync::mpsc;

use tauri::webview::PlatformWebview;
use webview2_com::{
    Microsoft::Web::WebView2::Win32::COREWEBVIEW2_CAPTURE_PREVIEW_IMAGE_FORMAT_PNG,
    CapturePreviewCompletedHandler,
};
use windows::Win32::{
    Foundation::HWND,
    System::Com::{IStream, STREAM_SEEK_END, STREAM_SEEK_SET},
    UI::{Shell::SHCreateMemStream, WindowsAndMessaging::IsWindowVisible},
};

use super::{failure, Capture};

const MAX_PNG_BYTES: u64 = 128 * 1024 * 1024;

fn read_png(stream: &IStream) -> Capture {
    let mut size = 0;
    // SAFETY: The callback owns the completed in-memory stream on its STA.
    unsafe { stream.Seek(0, STREAM_SEEK_END, Some(&mut size)) }
        .map_err(|error| failure("snapshot-size", error))?;
    if !(8..=MAX_PNG_BYTES).contains(&size) {
        return Err(failure("snapshot-size", "WebView2 returned an invalid PNG size."));
    }
    let mut bytes = vec![0_u8; size as usize];
    let mut read = 0;
    // SAFETY: The bounded byte count fits in u32 and matches the writable buffer.
    unsafe {
        stream.Seek(0, STREAM_SEEK_SET, None)
            .map_err(|error| failure("snapshot-rewind", error))?;
        stream.Read(bytes.as_mut_ptr().cast(), size as u32, Some(&mut read))
            .ok().map_err(|error| failure("snapshot-read", error))?;
    }
    if u64::from(read) != size {
        return Err(failure("snapshot-read", "WebView2 returned a truncated image."));
    }
    Ok(bytes)
}

fn begin(native: PlatformWebview, sender: mpsc::Sender<Capture>) -> Result<(), serde_json::Value> {
    let controller = native.controller();
    let mut host = HWND::default();
    // SAFETY: with_webview lends a live controller on WebView2's UI thread.
    unsafe { controller.ParentWindow(&mut host) }
        .map_err(|error| failure("snapshot-host", error))?;
    if host.is_invalid() || unsafe { IsWindowVisible(host) }.as_bool() {
        return Err(failure("snapshot-visibility", "WebView2 requires a hidden audit host."));
    }
    let view = unsafe { controller.CoreWebView2() }
        .map_err(|error| failure("snapshot-view", error))?;
    let stream = unsafe { SHCreateMemStream(None) }
        .ok_or_else(|| failure("snapshot-stream", "Cannot allocate the PNG stream."))?;
    // Retain the same stream until completion. Only owned bytes or an error
    // leave this apartment; the caller waits off the UI thread.
    let pending = stream.clone();
    let handler = CapturePreviewCompletedHandler::create(Box::new(move |status| {
        let result = status.map_err(|error| failure("snapshot-webview2", error))
            .and_then(|()| read_png(&pending));
        let _ = sender.send(result);
        Ok(())
    }));
    // SAFETY: WebView2 retains the stream and handler for this asynchronous call.
    unsafe { view.CapturePreview(COREWEBVIEW2_CAPTURE_PREVIEW_IMAGE_FORMAT_PNG, &stream, &handler) }
        .map_err(|error| failure("snapshot-capture", error))
}

pub(super) fn capture(native: PlatformWebview, sender: mpsc::Sender<Capture>) {
    if let Err(error) = begin(native, sender.clone()) {
        let _ = sender.send(Err(error));
    }
}

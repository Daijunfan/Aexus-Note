use std::sync::mpsc::Sender;

use tauri::webview::PlatformWebview;

type Completion = Sender<Result<Vec<u8>, String>>;

#[cfg(target_os = "macos")]
pub(super) fn capture(
    native: PlatformWebview,
    width: f64,
    height: f64,
    completion: Completion,
) -> Result<(), String> {
    use block2::RcBlock;
    use objc2::MainThreadMarker;
    use objc2_core_foundation::{CGPoint, CGRect, CGSize};
    use objc2_foundation::{NSData, NSError};
    use objc2_web_kit::{WKPDFConfiguration, WKWebView};

    let main_thread = MainThreadMarker::new()
        .ok_or_else(|| "PDF capture must run on the native UI thread.".to_owned())?;
    // Tauri's with_webview owns a live WKWebView for this main-thread callback.
    let view = unsafe { (native.inner() as *const WKWebView).as_ref() }
        .ok_or_else(|| "The native PDF webview is unavailable.".to_owned())?;
    let callback = RcBlock::new(move |data: *mut NSData, error: *mut NSError| {
        // WebKit retains both callback arguments until this callback returns.
        let result = unsafe {
            if let Some(error) = error.as_ref() {
                Err(error.localizedDescription().to_string())
            } else if let Some(data) = data.as_ref() {
                Ok(data.to_vec())
            } else {
                Err("WebKit did not return PDF data.".to_owned())
            }
        };
        let _ = completion.send(result);
    });
    // The configuration and completion block are copied/retained by WebKit.
    unsafe {
        let configuration = WKPDFConfiguration::new(main_thread);
        configuration.setRect(CGRect::new(
            CGPoint::new(0.0, 0.0),
            CGSize::new(width, height),
        ));
        view.createPDFWithConfiguration_completionHandler(Some(&configuration), &callback);
    }
    Ok(())
}

#[cfg(target_os = "windows")]
pub(super) fn capture(
    native: PlatformWebview,
    width: f64,
    height: f64,
    completion: Completion,
) -> Result<(), String> {
    use webview2_com::{
        Microsoft::Web::WebView2::Win32::{
            ICoreWebView2Environment6, ICoreWebView2_16,
            COREWEBVIEW2_PRINT_ORIENTATION_PORTRAIT,
        },
        PrintToPdfStreamCompletedHandler,
    };
    use windows::core::Interface;

    // with_webview runs on WebView2's STA thread. Never move COM interfaces to a worker.
    let result = unsafe {
        (|| -> windows::core::Result<()> {
            let environment: ICoreWebView2Environment6 = native.environment().cast()?;
            let settings = environment.CreatePrintSettings()?;
            settings.SetOrientation(COREWEBVIEW2_PRINT_ORIENTATION_PORTRAIT)?;
            // Match WKPDFConfiguration's one PDF point per native canvas unit.
            settings.SetPageWidth(width / 72.0)?;
            settings.SetPageHeight(height / 72.0)?;
            settings.SetScaleFactor(96.0 / 72.0)?;
            settings.SetMarginTop(0.0)?;
            settings.SetMarginBottom(0.0)?;
            settings.SetMarginLeft(0.0)?;
            settings.SetMarginRight(0.0)?;
            settings.SetShouldPrintBackgrounds(true)?;
            settings.SetShouldPrintSelectionOnly(false)?;
            settings.SetShouldPrintHeaderAndFooter(false)?;
            let view: ICoreWebView2_16 = native.controller().CoreWebView2()?.cast()?;
            let handler = PrintToPdfStreamCompletedHandler::create(Box::new(move |status, stream| {
                let result = status.map_err(|error| error.to_string()).and_then(|()| {
                    let stream = stream.ok_or_else(|| "WebView2 did not return a PDF stream.".to_owned())?;
                    read_pdf_stream(&stream)
                });
                let _ = completion.send(result);
                Ok(())
            }));
            view.PrintToPdfStream(&settings, &handler)
        })()
    };
    result.map_err(|error| format!("WebView2 PDF capture failed: {error}"))
}

#[cfg(target_os = "windows")]
pub(crate) fn read_pdf_stream(stream: &windows::Win32::System::Com::IStream) -> Result<Vec<u8>, String> {
    // Normalize the stream position before reading; no filesystem temporary is needed.
    unsafe {
        stream.Seek(0, windows::Win32::System::Com::STREAM_SEEK_SET, None)
            .map_err(|error| error.to_string())?;
    }
    let mut bytes = Vec::new();
    let mut buffer = [0_u8; 65_536];
    loop {
        let mut count = 0_u32;
        // The callback owns a valid seeked-to-start IStream; Read fills at most this buffer.
        unsafe {
            stream.Read(buffer.as_mut_ptr().cast(), buffer.len() as u32, Some(&mut count))
                .ok()
                .map_err(|error| error.to_string())?;
        }
        if count == 0 {
            return Ok(bytes);
        }
        bytes.extend_from_slice(&buffer[..count as usize]);
    }
}

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
pub(super) fn capture(
    _native: PlatformWebview,
    _width: f64,
    _height: f64,
    _completion: Completion,
) -> Result<(), String> {
    Err("Native vector PDF export is available on macOS and Windows.".to_owned())
}

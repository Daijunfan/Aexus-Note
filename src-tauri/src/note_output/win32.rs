use tauri::{webview::PlatformWebview, AppHandle, Manager};
use webview2_com::{
    Microsoft::Web::WebView2::Win32::{
        ICoreWebView2Environment6, ICoreWebView2_16,
        COREWEBVIEW2_PRINT_DIALOG_KIND_SYSTEM, COREWEBVIEW2_PRINT_ORIENTATION_PORTRAIT,
    },
    PrintToPdfStreamCompletedHandler,
};
use windows::core::Interface;

use crate::{pdf::PdfExportState, rich_text::document::ExportSpan};

use super::{document, renderer::{self, Completion, Mode, Output}};

pub(super) async fn export_pdf(
    app: &AppHandle,
    spans: Vec<ExportSpan>,
    title: String,
) -> Result<Vec<u8>, String> {
    let html = document::windows_html(&spans, &title, Mode::Pdf)?;
    let exports = app.state::<PdfExportState>().inner().clone();
    renderer::export_pdf(app, exports, html, title).await
}

pub(super) async fn print(
    app: &AppHandle,
    spans: Vec<ExportSpan>,
    title: String,
) -> Result<Option<String>, String> {
    let html = document::windows_html(&spans, &title, Mode::Print)?;
    let exports = app.state::<PdfExportState>().inner().clone();
    renderer::print(app, exports, html, title).await
}

pub(super) fn perform(native: PlatformWebview, mode: Mode, _title: &str, completion: Completion) -> Result<(), String> {
    // with_webview runs on the WebView2 STA. No COM interface leaves this callback.
    let result = unsafe {
        (|| -> windows::core::Result<()> {
            let view: ICoreWebView2_16 = native.controller().CoreWebView2()?.cast()?;
            if mode == Mode::Print {
                view.ShowPrintUI(COREWEBVIEW2_PRINT_DIALOG_KIND_SYSTEM)?;
                let _ = completion.send(Ok(Output::PrintDialogRequested));
                return Ok(());
            }
            let environment: ICoreWebView2Environment6 = native.environment().cast()?;
            let settings = environment.CreatePrintSettings()?;
            settings.SetOrientation(COREWEBVIEW2_PRINT_ORIENTATION_PORTRAIT)?;
            settings.SetPageWidth(8.5)?;
            settings.SetPageHeight(11.0)?;
            settings.SetScaleFactor(1.0)?;
            settings.SetMarginTop(0.75)?;
            settings.SetMarginBottom(0.75)?;
            settings.SetMarginLeft(0.75)?;
            settings.SetMarginRight(0.75)?;
            settings.SetShouldPrintBackgrounds(true)?;
            settings.SetShouldPrintSelectionOnly(false)?;
            settings.SetShouldPrintHeaderAndFooter(false)?;
            let handler = PrintToPdfStreamCompletedHandler::create(Box::new(move |status, stream| {
                let result = status.map_err(|error| error.to_string()).and_then(|()| {
                    let stream = stream.ok_or_else(|| "WebView2 did not return a note PDF stream.".to_owned())?;
                    crate::pdf::read_pdf_stream(&stream).map(Output::Pdf)
                });
                let _ = completion.send(result);
                Ok(())
            }));
            view.PrintToPdfStream(&settings, &handler)
        })()
    };
    result.map_err(|error| format!("Native note printing failed: {error}"))
}

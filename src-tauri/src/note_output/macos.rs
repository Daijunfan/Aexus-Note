//! Native NSTextView printing and CoreText PDF output; no document WebView is used.
use objc2::{rc::autoreleasepool, MainThreadMarker, MainThreadOnly};
use objc2_app_kit::{
    NSAppearance, NSAppearanceCustomization, NSAppearanceNameAqua, NSApplication, NSColor,
    NSPrintInfo, NSPrintOperation, NSPrintingPaginationMode, NSTextView,
};
use objc2_foundation::{NSCopying, NSPoint, NSRect, NSSize, NSString};
use tauri::AppHandle;

use crate::rich_text::{document::ExportSpan, macos::attributed_string};

pub(super) async fn export_pdf(
    _app: &AppHandle,
    spans: Vec<ExportSpan>,
    _title: String,
) -> Result<Vec<u8>, String> {
    tauri::async_runtime::spawn_blocking(move || super::macos_pdf::render(&spans))
        .await.map_err(|error| format!("The native note PDF task failed: {error}"))?
}

pub(super) async fn print(
    app: &AppHandle,
    spans: Vec<ExportSpan>,
    title: String,
) -> Result<Option<String>, String> {
    let (completion, mut receiver) = tauri::async_runtime::channel(1);
    app.run_on_main_thread(move || {
        let result = autoreleasepool(|_| print_on_main_thread(&spans, &title));
        let _ = completion.try_send(result);
    }).map_err(|error| format!("Cannot schedule native note printing: {error}"))?;
    receiver.recv().await
        .ok_or_else(|| "The native print request ended unexpectedly.".to_owned())??;
    Ok(None)
}

fn print_on_main_thread(spans: &[ExportSpan], title: &str) -> Result<(), String> {
    let main_thread = MainThreadMarker::new()
        .ok_or_else(|| "Native note printing must run on the UI thread.".to_owned())?;
    if NSPrintOperation::currentOperation(main_thread).is_some() {
        return Err("Another native print operation is in progress.".to_owned());
    }
    // The reference preserves the chosen printer/paper, changing only its margins
    // and pagination. PDF export separately uses fixed US Letter dimensions.
    let info = NSPrintInfo::sharedPrintInfo().copy();
    info.setTopMargin(48.0);
    info.setBottomMargin(48.0);
    info.setLeftMargin(54.0);
    info.setRightMargin(54.0);
    info.setHorizontallyCentered(false);
    info.setVerticallyCentered(false);
    info.setHorizontalPagination(NSPrintingPaginationMode::Fit);
    info.setVerticalPagination(NSPrintingPaginationMode::Automatic);
    let width = (info.paperSize().width - info.leftMargin() - info.rightMargin()).max(360.0);
    let view = NSTextView::initWithFrame(
        NSTextView::alloc(main_thread),
        NSRect::new(NSPoint::ZERO, NSSize::new(width, 800.0)),
    );
    // SAFETY: This is the immutable, system-provided Aqua appearance name.
    let appearance = NSAppearance::appearanceNamed(unsafe { NSAppearanceNameAqua });
    view.setAppearance(appearance.as_deref());
    view.setBackgroundColor(&NSColor::whiteColor());
    view.setDrawsBackground(true);
    view.setTextColor(Some(&NSColor::blackColor()));
    view.setEditable(false);
    let attributed = attributed_string(spans);
    // SAFETY: The view stays retained through the operation and owns its storage.
    let storage = unsafe { view.textStorage() }
        .ok_or_else(|| "The native print text storage is unavailable.".to_owned())?;
    storage.setAttributedString(&attributed);
    view.sizeToFit();
    let operation = NSPrintOperation::printOperationWithView_printInfo(&view, &info);
    operation.setShowsPrintPanel(true);
    operation.setShowsProgressPanel(true);
    operation.setJobTitle(Some(&NSString::from_str(title)));
    let application = NSApplication::sharedApplication(main_thread);
    if let Some(host) = application.keyWindow().or_else(|| application.mainWindow()) {
        // SAFETY: The retained host is a live NSWindow. Nil delegate/selector/context
        // matches the reference's sheet API; AppKit owns the running operation.
        unsafe {
            operation.runOperationModalForWindow_delegate_didRunSelector_contextInfo(
                &host, None, None, std::ptr::null_mut(),
            );
        }
    } else {
        // false also means user cancellation; the API promises only a requested dialog.
        let _ = operation.runOperation();
    }
    Ok(())
}

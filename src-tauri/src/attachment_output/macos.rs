//! AppKit file artwork, explicit Finder selection, and native OS file drag-out.
use std::path::PathBuf;

use objc2::{
    define_class, msg_send,
    rc::{autoreleasepool, Retained},
    runtime::{NSObject, NSObjectProtocol, ProtocolObject},
    AnyThread, MainThreadMarker, MainThreadOnly,
};
use objc2_app_kit::{
    NSApplication, NSBitmapImageFileType, NSBitmapImageRep, NSDragOperation, NSDraggingContext,
    NSDraggingItem, NSDraggingSession, NSDraggingSource, NSEvent, NSEventModifierFlags,
    NSEventType, NSImage, NSPasteboardWriting, NSView, NSWindow, NSWorkspace,
};
use objc2_foundation::{NSArray, NSDictionary, NSPoint, NSRect, NSSize, NSString, NSURL};
use tauri::{AppHandle, WebviewWindow};

use super::Reveal;

define_class!(
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "AexusAttachmentDragSource"]
    struct AttachmentDragSource;

    unsafe impl NSObjectProtocol for AttachmentDragSource {}

    unsafe impl NSDraggingSource for AttachmentDragSource {
        #[unsafe(method(draggingSession:sourceOperationMaskForDraggingContext:))]
        fn dragging_session_source_operation_mask(
            &self,
            _session: &NSDraggingSession,
            _context: NSDraggingContext,
        ) -> NSDragOperation {
            NSDragOperation::Copy
        }
    }
);

impl AttachmentDragSource {
    fn new(mtm: MainThreadMarker) -> Retained<Self> {
        // SAFETY: AttachmentDragSource inherits directly from NSObject with no ivars.
        unsafe { msg_send![mtm.alloc::<Self>(), init] }
    }

    fn shared(mtm: MainThreadMarker) -> Retained<Self> {
        thread_local! {
            static SHARED: std::cell::OnceCell<Retained<AttachmentDragSource>> =
                const { std::cell::OnceCell::new() };
        }
        SHARED.with(|cell| cached_or_init(cell, || Self::new(mtm)))
    }
}

fn cached_or_init<T: Clone>(slot: &std::cell::OnceCell<T>, init: impl FnOnce() -> T) -> T {
    slot.get_or_init(init).clone()
}

fn is_reusable_drag_event(event_type: NSEventType) -> bool {
    matches!(event_type, NSEventType::LeftMouseDown | NSEventType::LeftMouseDragged)
}

pub(super) async fn start_drag(
    app: &AppHandle,
    window: WebviewWindow,
    selection: Reveal,
) -> Result<(), String> {
    let handle = app.clone();
    let (sender, mut receiver) = tauri::async_runtime::channel(1);
    app.run_on_main_thread(move || {
        let result = autoreleasepool(|_| start_drag_on_main_thread(&handle, &window, &selection));
        let _ = sender.try_send(result);
    }).map_err(|error| format!("Cannot schedule native file drag: {error}"))?;
    receiver.recv().await.ok_or_else(|| "Native file drag was interrupted.".to_owned())?
}

fn start_drag_on_main_thread(
    app: &AppHandle,
    window: &WebviewWindow,
    selection: &Reveal,
) -> Result<(), String> {
    let mtm = MainThreadMarker::new()
        .ok_or_else(|| "Native file dragging must run on the UI thread.".to_owned())?;
    selection.check(app, &selection.path)?;

    let ns_window_ptr = window.ns_window()
        .map_err(|error| format!("Cannot access native window for dragging: {error}"))?;
    // SAFETY: Tauri's WebviewWindow::ns_window() returns a valid NSWindow pointer on the main thread.
    let ns_window: &NSWindow = unsafe { &*(ns_window_ptr as *const NSWindow) };
    let content_view: Retained<NSView> = ns_window.contentView()
        .ok_or_else(|| "The window has no content view for dragging.".to_owned())?;

    let url = NSURL::from_file_path(&selection.path)
        .ok_or_else(|| "Cannot create the attachment file URL.".to_owned())?;
    let writer: &ProtocolObject<dyn NSPasteboardWriting> = ProtocolObject::from_ref(&*url);
    let item = NSDraggingItem::initWithPasteboardWriter(NSDraggingItem::alloc(), writer);

    // Build a clean scaled thumbnail preview (actual image if decodable, else system file icon).
    let preview: Retained<NSImage> = NSImage::initWithContentsOfURL(NSImage::alloc(), &url)
        .unwrap_or_else(|| {
            let path_str = selection.path.to_str().unwrap_or_default();
            NSWorkspace::sharedWorkspace().iconForFile(&NSString::from_str(path_str))
        });
    let raw_size = preview.size();
    let (mut w, mut h) = if raw_size.width > 1.0 && raw_size.height > 1.0 {
        (raw_size.width, raw_size.height)
    } else {
        (96.0, 96.0)
    };
    let max_dim = 148.0;
    let scale = (max_dim / w.max(h)).min(1.0);
    w = (w * scale).max(48.0);
    h = (h * scale).max(48.0);
    preview.setSize(NSSize::new(w, h));

    let current_event = NSApplication::sharedApplication(mtm)
        .currentEvent()
        .filter(|ev| is_reusable_drag_event(ev.r#type()) && ev.windowNumber() == ns_window.windowNumber());
    let event: Retained<NSEvent> = if let Some(ev) = current_event {
        ev
    } else {
        let loc = ns_window.mouseLocationOutsideOfEventStream();
        NSEvent::mouseEventWithType_location_modifierFlags_timestamp_windowNumber_context_eventNumber_clickCount_pressure(
            NSEventType::LeftMouseDragged,
            loc,
            NSEventModifierFlags::empty(),
            0.0,
            ns_window.windowNumber(),
            None,
            0,
            1,
            1.0,
        ).ok_or_else(|| "Cannot synthesize mouse event for file drag.".to_owned())?
    };

    let loc_in_view = content_view.convertPoint_fromView(event.locationInWindow(), None);
    let frame = NSRect::new(
        NSPoint::new(loc_in_view.x - w * 0.5, loc_in_view.y - h * 0.5),
        NSSize::new(w, h),
    );
    // SAFETY: preview is a valid NSImage retained across this call.
    unsafe { item.setDraggingFrame_contents(frame, Some(&preview)) };

    let items = NSArray::<NSDraggingItem>::from_slice(&[&*item]);
    let source = AttachmentDragSource::shared(mtm);
    let source_proto: &ProtocolObject<dyn NSDraggingSource> = ProtocolObject::from_ref(&*source);
    let _session = content_view.beginDraggingSessionWithItems_event_source(&items, &event, source_proto);
    Ok(())
}

pub(super) async fn reveal(app: &AppHandle, selection: Reveal) -> Result<(), String> {
    let handle = app.clone();
    let (sender, mut receiver) = tauri::async_runtime::channel(1);
    app.run_on_main_thread(move || {
        let result = autoreleasepool(|_| {
            let url = NSURL::from_file_path(&selection.path)
                .ok_or_else(|| "Cannot create the attachment file URL.".to_owned())?;
            let urls = NSArray::<NSURL>::from_slice(&[&url]);
            selection.check(&handle, &selection.path)?;
            NSWorkspace::sharedWorkspace().activateFileViewerSelectingURLs(&urls);
            Ok(())
        });
        let _ = sender.try_send(result);
    }).map_err(|error| format!("Cannot schedule Finder selection: {error}"))?;
    receiver.recv().await.ok_or_else(|| "Finder selection was interrupted.".to_owned())?
}

pub(super) async fn file_icon(_app: &AppHandle, path: PathBuf) -> Result<Vec<u8>, String> {
    tauri::async_runtime::spawn_blocking(move || autoreleasepool(|_| {
        let name = path.to_str().ok_or_else(|| "Invalid file artwork path.".to_owned())?;
        let icon = NSWorkspace::sharedWorkspace().iconForFile(&NSString::from_str(name));
        let tiff = icon.TIFFRepresentation()
            .ok_or_else(|| "The system file icon has no bitmap.".to_owned())?;
        let images = NSBitmapImageRep::imageRepsWithData(&tiff);
        // The source browser displays 48pt icons. Select the smallest system
        // representation covering 2x, or the largest available smaller icon.
        let bitmap = (0..images.count())
            .filter_map(|index| images.objectAtIndex(index).downcast::<NSBitmapImageRep>().ok())
            .filter(|rep| rep.pixelsWide() > 0 && rep.pixelsHigh() > 0)
            .min_by_key(|rep| {
                let side = rep.pixelsWide().min(rep.pixelsHigh());
                (side < 96, side.abs_diff(96))
            }).ok_or_else(|| "Cannot decode the system file icon.".to_owned())?;
        // SAFETY: The empty properties dictionary selects AppKit's PNG defaults.
        let png = unsafe {
            bitmap.representationUsingType_properties(NSBitmapImageFileType::PNG, &NSDictionary::new())
        }.ok_or_else(|| "Cannot encode the system file icon.".to_owned())?;
        Ok(png.to_vec())
    })).await.map_err(|error| format!("Cannot prepare the file icon: {error}"))?
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::OnceCell;
    use std::sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    };

    #[test]
    fn drag_event_guard_only_reuses_left_mouse_down_or_dragged() {
        assert!(is_reusable_drag_event(NSEventType::LeftMouseDown));
        assert!(is_reusable_drag_event(NSEventType::LeftMouseDragged));
        for rejected in [
            NSEventType::LeftMouseUp,
            NSEventType::RightMouseDown,
            NSEventType::MouseMoved,
            NSEventType::KeyDown,
            NSEventType::ApplicationDefined,
            NSEventType::AppKitDefined,
        ] {
            assert!(!is_reusable_drag_event(rejected), "unexpected reuse for {rejected:?}");
        }
    }

    #[test]
    fn drag_source_cache_retains_instance_across_session_drops() {
        let slot: OnceCell<Arc<AtomicUsize>> = OnceCell::new();
        let created = Arc::new(AtomicUsize::new(0));
        let first = cached_or_init(&slot, || {
            created.fetch_add(1, Ordering::SeqCst);
            Arc::new(AtomicUsize::new(42))
        });
        assert_eq!(Arc::strong_count(&first), 2);
        let first_ptr = Arc::as_ptr(&first);
        drop(first);
        // The slot keeps the drag source alive after the caller's handle drops.
        let second = cached_or_init(&slot, || {
            created.fetch_add(1, Ordering::SeqCst);
            Arc::new(AtomicUsize::new(99))
        });
        assert_eq!(created.load(Ordering::SeqCst), 1);
        assert_eq!(Arc::as_ptr(&second), first_ptr);
        assert_eq!(Arc::strong_count(&second), 2);
        if let Some(mtm) = MainThreadMarker::new() {
            let a = AttachmentDragSource::shared(mtm);
            let a_ptr = Retained::as_ptr(&a);
            drop(a);
            let b = AttachmentDragSource::shared(mtm);
            assert_eq!(Retained::as_ptr(&b), a_ptr);
        }
    }
}

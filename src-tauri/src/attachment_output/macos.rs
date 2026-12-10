//! AppKit file artwork and explicit Finder selection for authorized local files.
use std::path::PathBuf;

use objc2::rc::autoreleasepool;
use objc2_app_kit::{NSBitmapImageFileType, NSBitmapImageRep, NSWorkspace};
use objc2_foundation::{NSArray, NSDictionary, NSString, NSURL};
use tauri::AppHandle;

use super::Reveal;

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

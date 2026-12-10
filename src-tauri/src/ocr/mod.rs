//! Tauri resource adapter for the shared, read-only native text extractor.

pub(crate) use aexus_note_native_text::extract;

/// Setup records only the bundled resource path. Actual PDF loading is lazy.
pub(crate) fn configure_resources<R: tauri::Runtime>(app: &tauri::AppHandle<R>) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        use tauri::Manager;

        let resource_dir = app.path().resource_dir()
            .map_err(|error| format!("Cannot locate the application PDF resources: {error}"));
        aexus_note_native_text::configure_resources(resource_dir)
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = app;
        Ok(())
    }
}

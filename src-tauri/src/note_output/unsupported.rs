use tauri::AppHandle;

use crate::rich_text::document::ExportSpan;

pub(super) async fn export_pdf(
    _app: &AppHandle,
    _spans: Vec<ExportSpan>,
    _title: String,
) -> Result<Vec<u8>, String> {
    Err("Native note PDF export is available on macOS and Windows.".to_owned())
}

pub(super) async fn print(
    _app: &AppHandle,
    _spans: Vec<ExportSpan>,
    _title: String,
) -> Result<Option<String>, String> {
    Err("Native note printing is available on macOS and Windows.".to_owned())
}

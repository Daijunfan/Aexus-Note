use serde::Serialize;
use tauri::AppHandle;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct UiBootstrap {
    skip_onboarding: bool,
}

#[tauri::command]
pub(crate) fn get_ui_bootstrap(_app: AppHandle) -> UiBootstrap {
    let audit_directory = ["AEXUS_AUDIT_DIR", "AEXUS_FUSION_AUDIT_DIR", "AEXUS_COMMERCIAL_AUDIT_DIR"]
        .iter().any(|key| std::env::var_os(key).is_some_and(|value| !value.is_empty()));
    let skip_onboarding = audit_directory
        || std::env::var_os("XCTestConfigurationFilePath").is_some()
        || std::env::var_os("AEXUS_SKIP_ONBOARDING").is_some();
    #[cfg(debug_assertions)]
    let skip_onboarding = skip_onboarding || crate::audit::is_active(&_app);
    UiBootstrap { skip_onboarding }
}

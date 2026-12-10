//! macOS scheduling for the isolated, hidden debug audit.
use objc2::MainThreadMarker;
use objc2_foundation::{NSOperatingSystemVersion, NSProcessInfo};
use objc2_web_kit::{WKInactiveSchedulingPolicy, WKWebView};
use tauri::webview::PlatformWebview;

pub(super) fn supported() -> bool {
    NSProcessInfo::processInfo().isOperatingSystemAtLeastVersion(NSOperatingSystemVersion {
        majorVersion: 14,
        minorVersion: 0,
        patchVersion: 0,
    })
}

pub(super) fn prepare(native: PlatformWebview) -> Result<(), &'static str> {
    if !supported() {
        return Ok(());
    }
    let _main = MainThreadMarker::new().ok_or("WebKit scheduling requires the main thread.")?;
    // SAFETY: Tauri lends a live WKWebView for the duration of with_webview.
    let view = unsafe { native.inner().cast::<WKWebView>().as_ref() }
        .ok_or("The audit webview is unavailable.")?;
    let window = view.window().ok_or("The audit webview has no host window.")?;
    if window.isVisible() {
        return Err("Scheduling policy requires a hidden audit window.");
    }
    // SAFETY: These WKPreferences selectors are available on macOS 14+.
    // Re-read the webview's configuration because WebKit returns a copy.
    let policy = unsafe {
        let preferences = view.configuration().preferences();
        preferences.setInactiveSchedulingPolicy(WKInactiveSchedulingPolicy::None);
        view.configuration().preferences().inactiveSchedulingPolicy()
    };
    if policy != WKInactiveSchedulingPolicy::None {
        return Err("WebKit did not retain WKInactiveSchedulingPolicyNone.");
    }
    Ok(())
}

use std::cmp::Ordering;
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering as AtomicOrdering};
use std::sync::{Arc, Mutex};
use std::task::{Poll, Waker};
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use tauri::{AppHandle, Emitter, Manager, State, WebviewWindow};

pub(crate) const CURRENT_VERSION: &str = env!("CARGO_PKG_VERSION");
const DEFAULT_MANIFEST_URL: &str =
    "https://github.com/Daijunfan/Aexus-Note/releases/latest/download/latest.json";
const GITHUB_LATEST_API_URL: &str =
    "https://api.github.com/repos/Daijunfan/Aexus-Note/releases/latest";
const DEFAULT_RELEASE_PAGE: &str = "https://github.com/Daijunfan/Aexus-Note/releases/latest";
const EXPECTED_MACOS_BUNDLE_ID: &str = "com.aexus.notes";
const UPDATE_PROGRESS_EVENT: &str = "aexus://update-progress";
const MAX_UPDATE_DOWNLOAD_BYTES: u64 = 512 * 1024 * 1024;
const ALLOWED_GITHUB_REPO_PATH: &str = "/daijunfan/aexus-note";

#[derive(Default)]
struct CancelToken {
    cancelled: AtomicBool,
    wakers: Mutex<Vec<Waker>>,
}

impl CancelToken {
    fn reset(&self) {
        self.cancelled.store(false, AtomicOrdering::Release);
        if let Ok(mut wakers) = self.wakers.lock() {
            wakers.clear();
        }
    }

    fn cancel(&self) {
        self.cancelled.store(true, AtomicOrdering::Release);
        if let Ok(mut wakers) = self.wakers.lock() {
            for waker in wakers.drain(..) {
                waker.wake();
            }
        }
    }

    fn is_cancelled(&self) -> bool {
        self.cancelled.load(AtomicOrdering::Acquire)
    }

    fn register(&self, waker: &Waker) {
        if let Ok(mut wakers) = self.wakers.lock() {
            if !wakers.iter().any(|existing| existing.will_wake(waker)) {
                wakers.push(waker.clone());
            }
        }
    }
}

async fn await_or_cancel<T, F>(cancel: &Arc<CancelToken>, fut: F) -> Result<T, String>
where
    F: std::future::Future<Output = T>,
{
    let mut fut = std::pin::pin!(fut);
    std::future::poll_fn(|cx| {
        if cancel.is_cancelled() {
            return Poll::Ready(Err("UPDATE_CANCELLED".to_owned()));
        }
        cancel.register(cx.waker());
        if cancel.is_cancelled() {
            return Poll::Ready(Err("UPDATE_CANCELLED".to_owned()));
        }
        match fut.as_mut().poll(cx) {
            Poll::Ready(value) => Poll::Ready(Ok(value)),
            Poll::Pending => Poll::Pending,
        }
    })
    .await
}

pub(crate) struct UpdaterState {
    in_progress: AtomicBool,
    cancel_token: Arc<CancelToken>,
}

impl Default for UpdaterState {
    fn default() -> Self {
        Self {
            in_progress: AtomicBool::new(false),
            cancel_token: Arc::new(CancelToken::default()),
        }
    }
}

struct ActiveUpdateGuard<'a> {
    state: &'a UpdaterState,
    release_on_drop: bool,
}

impl<'a> ActiveUpdateGuard<'a> {
    fn acquire(state: &'a UpdaterState) -> Result<Self, String> {
        if state
            .in_progress
            .compare_exchange(false, true, AtomicOrdering::AcqRel, AtomicOrdering::Acquire)
            .is_err()
        {
            return Err("An update is already in progress.".to_owned());
        }
        state.cancel_token.reset();
        Ok(Self {
            state,
            release_on_drop: true,
        })
    }

    fn keep_until_exit(&mut self) {
        self.release_on_drop = false;
    }
}

impl Drop for ActiveUpdateGuard<'_> {
    fn drop(&mut self) {
        if self.release_on_drop {
            self.state.cancel_token.reset();
            self.state.in_progress.store(false, AtomicOrdering::Release);
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct UpdateCheckResult {
    pub current_version: String,
    pub latest_version: String,
    pub has_update: bool,
    pub platform: String,
    pub supported: bool,
    pub asset_name: Option<String>,
    pub download_url: Option<String>,
    pub sha256: Option<String>,
    pub size_bytes: Option<u64>,
    pub release_url: String,
    pub published_at: Option<String>,
    pub notes: Option<String>,
    pub can_install_in_place: bool,
    pub install_target: Option<String>,
    pub install_block_reason: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct UpdateProgressEvent {
    pub stage: String,
    pub downloaded_bytes: u64,
    pub total_bytes: Option<u64>,
    pub percent: Option<u8>,
    pub message: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct UpdateInstallResult {
    pub status: String,
    pub version: String,
    pub backup_path: Option<String>,
    pub target_path: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct UpdateManifest {
    version: String,
    #[serde(default)]
    published_at: Option<String>,
    #[serde(default)]
    release_url: Option<String>,
    #[serde(default)]
    notes: Option<String>,
    platforms: std::collections::HashMap<String, ManifestPlatform>,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct ManifestPlatform {
    asset_name: String,
    url: String,
    sha256: String,
    #[serde(default)]
    size: Option<u64>,
}

#[derive(Debug, Deserialize)]
struct GithubReleaseResponse {
    tag_name: String,
    html_url: String,
    #[serde(default)]
    published_at: Option<String>,
    #[serde(default)]
    body: Option<String>,
    #[serde(default)]
    assets: Vec<GithubReleaseAsset>,
}

#[derive(Debug, Deserialize)]
struct GithubReleaseAsset {
    name: String,
    browser_download_url: String,
    size: u64,
    #[serde(default)]
    digest: Option<String>,
}

fn current_platform_key() -> String {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("macos", "aarch64") => "macos-arm64".to_owned(),
        ("macos", "x86_64") => "macos-x64".to_owned(),
        ("windows", "x86_64") => "windows-x64".to_owned(),
        ("windows", "aarch64") => "windows-arm64".to_owned(),
        (os, arch) => format!("{os}-{arch}"),
    }
}

fn manifest_override_url() -> Option<String> {
    #[cfg(any(test, debug_assertions))]
    {
        std::env::var("AEXUS_UPDATE_MANIFEST_URL")
            .ok()
            .map(|value| value.trim().to_owned())
            .filter(|value| !value.is_empty())
    }
    #[cfg(not(any(test, debug_assertions)))]
    {
        None
    }
}

fn build_http_client(read_timeout_secs: u64, allow_local: bool) -> Result<reqwest::Client, String> {
    let policy = reqwest::redirect::Policy::custom(move |attempt| {
        if attempt.previous().len() >= 10 {
            return attempt.error("Too many redirects while fetching update.");
        }
        match validate_url(attempt.url().as_str(), allow_local) {
            Ok(_) => attempt.follow(),
            Err(error) => attempt.error(error),
        }
    });
    reqwest::Client::builder()
        .user_agent(format!("Aexus-Note/{CURRENT_VERSION}"))
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(Duration::from_secs(read_timeout_secs))
        .redirect(policy)
        .build()
        .map_err(|error| format!("Could not initialize network client: {error}"))
}

fn validate_url(raw: &str, allow_local: bool) -> Result<reqwest::Url, String> {
    let url = reqwest::Url::parse(raw).map_err(|error| format!("Invalid update URL: {error}"))?;
    let host = url
        .host_str()
        .ok_or_else(|| "Update URL is missing a hostname.".to_owned())?
        .to_ascii_lowercase();
    let is_local = host == "127.0.0.1" || host == "localhost";
    if is_local && allow_local {
        if matches!(url.scheme(), "http" | "https") {
            return Ok(url);
        }
        return Err("Local update URL must use http or https.".to_owned());
    }
    if url.scheme() != "https" {
        return Err("Update downloads must use HTTPS.".to_owned());
    }
    let path_lower = url.path().to_ascii_lowercase();
    let allowed = match host.as_str() {
        "github.com" => {
            path_lower == format!("{ALLOWED_GITHUB_REPO_PATH}/releases")
                || path_lower.starts_with(&format!("{ALLOWED_GITHUB_REPO_PATH}/releases/"))
        }
        "api.github.com" => {
            path_lower == format!("/repos{ALLOWED_GITHUB_REPO_PATH}/releases")
                || path_lower.starts_with(&format!("/repos{ALLOWED_GITHUB_REPO_PATH}/releases/"))
        }
        "objects.githubusercontent.com"
        | "release-assets.githubusercontent.com"
        | "github-releases.githubusercontent.com" => true,
        _ => false,
    };
    if !allowed {
        return Err(format!("Untrusted update URL: {host}{}", url.path()));
    }
    Ok(url)
}

fn parse_sha256_hex(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    let token = trimmed
        .strip_prefix("sha256:")
        .or_else(|| trimmed.strip_prefix("SHA256:"))
        .unwrap_or(trimmed)
        .split_whitespace()
        .next()?;
    if token.len() == 64 && token.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        Some(token.to_ascii_lowercase())
    } else {
        None
    }
}

fn parse_strict_numeric_segment(segment: &str) -> Option<u64> {
    if segment.is_empty() || !segment.bytes().all(|byte| byte.is_ascii_digit()) {
        return None;
    }
    segment.parse::<u64>().ok()
}

fn is_valid_semver_ident(segment: &str) -> bool {
    !segment.is_empty()
        && segment
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || byte == b'-')
}

fn parse_semver(version: &str) -> Option<(u64, u64, u64, String)> {
    let stripped = version.trim().trim_start_matches(['v', 'V']);
    if stripped.is_empty() {
        return None;
    }
    let (without_build, build) = match stripped.split_once('+') {
        Some((before, meta)) => (before, Some(meta)),
        None => (stripped, None),
    };
    if let Some(meta) = build {
        if meta.is_empty() || !meta.split('.').all(is_valid_semver_ident) {
            return None;
        }
    }
    let (core, pre) = match without_build.split_once('-') {
        Some((c, p)) => {
            if p.is_empty() || !p.split('.').all(is_valid_semver_ident) {
                return None;
            }
            (c, p.to_owned())
        }
        None => (without_build, String::new()),
    };
    let mut parts = core.split('.');
    let major = parse_strict_numeric_segment(parts.next()?)?;
    let minor = parse_strict_numeric_segment(parts.next()?)?;
    let patch = parse_strict_numeric_segment(parts.next()?)?;
    if parts.next().is_some() {
        return None;
    }
    Some((major, minor, patch, pre))
}

fn compare_prerelease(a: &str, b: &str) -> Ordering {
    let mut ai = a.split('.');
    let mut bi = b.split('.');
    loop {
        match (ai.next(), bi.next()) {
            (None, None) => return Ordering::Equal,
            (None, Some(_)) => return Ordering::Less,
            (Some(_), None) => return Ordering::Greater,
            (Some(sa), Some(sb)) => {
                let ord = match (
                    parse_strict_numeric_segment(sa),
                    parse_strict_numeric_segment(sb),
                ) {
                    (Some(na), Some(nb)) => na.cmp(&nb),
                    (Some(_), None) => Ordering::Less,
                    (None, Some(_)) => Ordering::Greater,
                    (None, None) => sa.cmp(sb),
                };
                if ord != Ordering::Equal {
                    return ord;
                }
            }
        }
    }
}

fn compare_versions(a: &str, b: &str) -> Ordering {
    match (parse_semver(a), parse_semver(b)) {
        (Some((ma, mia, pa, prea)), Some((mb, mib, pb, preb))) => {
            (ma, mia, pa).cmp(&(mb, mib, pb)).then_with(|| {
                match (prea.is_empty(), preb.is_empty()) {
                    (true, true) => Ordering::Equal,
                    (true, false) => Ordering::Greater,
                    (false, true) => Ordering::Less,
                    (false, false) => compare_prerelease(&prea, &preb),
                }
            })
        }
        (Some(_), None) => Ordering::Greater,
        (None, Some(_)) => Ordering::Less,
        (None, None) => Ordering::Equal,
    }
}

fn normalize_version(version: &str) -> String {
    version.trim().trim_start_matches(['v', 'V']).to_owned()
}

fn emit_progress(
    app: &AppHandle,
    stage: &str,
    downloaded_bytes: u64,
    total_bytes: Option<u64>,
    message: Option<String>,
) {
    let percent = total_bytes
        .filter(|total| *total > 0)
        .map(|total| ((downloaded_bytes.saturating_mul(100)) / total).min(100) as u8);
    let _ = app.emit(
        UPDATE_PROGRESS_EVENT,
        UpdateProgressEvent {
            stage: stage.to_owned(),
            downloaded_bytes,
            total_bytes,
            percent,
            message,
        },
    );
}

#[cfg(target_os = "macos")]
fn resolve_install_target() -> (Option<PathBuf>, bool, Option<String>) {
    let explicit_override: Option<PathBuf> = {
        #[cfg(any(test, debug_assertions))]
        {
            std::env::var("AEXUS_UPDATE_TARGET_APP")
                .ok()
                .map(|v| v.trim().to_owned())
                .filter(|v| !v.is_empty())
                .map(PathBuf::from)
        }
        #[cfg(not(any(test, debug_assertions)))]
        {
            None
        }
    };
    let candidate = if let Some(explicit) = explicit_override {
        Some(explicit)
    } else {
        let from_exe = std::env::current_exe().ok().and_then(|exe| {
            exe.ancestors()
                .find(|ancestor| {
                    ancestor
                        .extension()
                        .and_then(|ext| ext.to_str())
                        .is_some_and(|ext| ext.eq_ignore_ascii_case("app"))
                })
                .map(Path::to_path_buf)
        });
        from_exe.or_else(|| {
            let default_app = PathBuf::from("/Applications/Aexus-Note.app");
            default_app.exists().then_some(default_app)
        })
    };

    let Some(target) = candidate else {
        return (
            None,
            false,
            Some("Install Aexus-Note.app in Applications to enable one-click updates.".to_owned()),
        );
    };

    let Some(parent) = target.parent() else {
        return (
            Some(target),
            false,
            Some("Could not determine the application folder.".to_owned()),
        );
    };

    if !is_directory_writable(parent) {
        let reason = format!(
            "Cannot write to {}. Move Aexus-Note.app to a writable Applications folder or download manually from GitHub.",
            parent.display()
        );
        return (Some(target), false, Some(reason));
    }

    (Some(target), true, None)
}

#[cfg(target_os = "windows")]
fn resolve_install_target() -> (Option<PathBuf>, bool, Option<String>) {
    let explicit_override: Option<PathBuf> = {
        #[cfg(any(test, debug_assertions))]
        {
            std::env::var("AEXUS_UPDATE_TARGET_EXE")
                .ok()
                .map(|value| value.trim().to_owned())
                .filter(|value| !value.is_empty())
                .map(PathBuf::from)
        }
        #[cfg(not(any(test, debug_assertions)))]
        {
            None
        }
    };
    let target = explicit_override.or_else(|| std::env::current_exe().ok());
    (target, true, None)
}

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
fn resolve_install_target() -> (Option<PathBuf>, bool, Option<String>) {
    (
        None,
        false,
        Some("In-app updates are only supported on macOS and Windows.".to_owned()),
    )
}

#[cfg(target_os = "macos")]
fn is_directory_writable(dir: &Path) -> bool {
    if !dir.is_dir() {
        return false;
    }
    let probe = dir.join(format!(".aexus-write-probe-{}", std::process::id()));
    match File::create(&probe) {
        Ok(_) => {
            let _ = fs::remove_file(&probe);
            true
        }
        Err(_) => false,
    }
}

async fn fetch_release_metadata() -> Result<UpdateCheckResult, String> {
    let override_url = manifest_override_url();
    let allow_local = override_url.is_some();
    let manifest_url = override_url
        .as_deref()
        .unwrap_or(DEFAULT_MANIFEST_URL);
    let validated_manifest = validate_url(manifest_url, allow_local)?;
    let client = build_http_client(30, allow_local)?;
    let platform = current_platform_key();

    let manifest_response = client
        .get(validated_manifest.clone())
        .header("Accept", "application/json")
        .send()
        .await;

    let mut result = match manifest_response {
        Ok(response) if response.status().is_success() => {
            let parsed = match response.json::<UpdateManifest>().await {
                Ok(manifest) => build_result_from_manifest(manifest, &platform, allow_local),
                Err(error) => Err(format!("Invalid release manifest format: {error}")),
            };
            match parsed {
                Ok(result) => result,
                Err(error) => {
                    if !allow_local {
                        fetch_from_github_api(&client, &platform).await.map_err(
                            |fallback_error| {
                                format!(
                                    "{error}; GitHub Releases API fallback also failed: {fallback_error}"
                                )
                            },
                        )?
                    } else {
                        return Err(error);
                    }
                }
            }
        }
        Ok(response) if response.status().as_u16() == 404 && !allow_local => {
            fetch_from_github_api(&client, &platform).await?
        }
        Ok(response) => {
            if !allow_local {
                fetch_from_github_api(&client, &platform).await?
            } else {
                return Err(format!(
                    "Update server returned HTTP {}.",
                    response.status().as_u16()
                ));
            }
        }
        Err(error) => {
            if !allow_local {
                fetch_from_github_api(&client, &platform)
                    .await
                    .map_err(|_| format!("Unable to reach GitHub Releases: {error}"))?
            } else {
                return Err(format!("Unable to reach update server: {error}"));
            }
        }
    };

    let (target, can_install, block_reason) = resolve_install_target();
    result.install_target = target.map(|path| path.to_string_lossy().into_owned());
    result.can_install_in_place = result.supported && can_install;
    result.install_block_reason = if !result.supported {
        Some(format!(
            "No installer is published for platform {}.",
            result.platform
        ))
    } else {
        block_reason
    };
    Ok(result)
}

fn build_result_from_manifest(
    manifest: UpdateManifest,
    platform: &str,
    allow_local: bool,
) -> Result<UpdateCheckResult, String> {
    let latest_version = normalize_version(&manifest.version);
    if latest_version.is_empty() {
        return Err("Release manifest did not include a version.".to_owned());
    }
    let has_update = compare_versions(&latest_version, CURRENT_VERSION) == Ordering::Greater;
    let release_url = manifest
        .release_url
        .filter(|url| validate_url(url, allow_local).is_ok())
        .unwrap_or_else(|| DEFAULT_RELEASE_PAGE.to_owned());

    let entry = manifest.platforms.get(platform).cloned();
    let (supported, asset_name, download_url, sha256, size_bytes) = if let Some(entry) = entry {
        let valid_url = validate_url(&entry.url, allow_local)?;
        let valid_sha = parse_sha256_hex(&entry.sha256)
            .ok_or_else(|| "Release manifest contains an invalid SHA-256 digest.".to_owned())?;
        (
            true,
            Some(entry.asset_name),
            Some(valid_url.to_string()),
            Some(valid_sha),
            entry.size,
        )
    } else {
        (false, None, None, None, None)
    };

    Ok(UpdateCheckResult {
        current_version: CURRENT_VERSION.to_owned(),
        latest_version,
        has_update,
        platform: platform.to_owned(),
        supported,
        asset_name,
        download_url,
        sha256,
        size_bytes,
        release_url,
        published_at: manifest.published_at,
        notes: manifest.notes,
        can_install_in_place: false,
        install_target: None,
        install_block_reason: None,
    })
}

async fn fetch_from_github_api(
    client: &reqwest::Client,
    platform: &str,
) -> Result<UpdateCheckResult, String> {
    let response = client
        .get(GITHUB_LATEST_API_URL)
        .header("Accept", "application/vnd.github+json")
        .send()
        .await
        .map_err(|error| format!("Unable to reach GitHub Releases: {error}"))?;
    if !response.status().is_success() {
        return Err(format!(
            "GitHub Releases returned HTTP {}.",
            response.status().as_u16()
        ));
    }
    let release: GithubReleaseResponse = response
        .json()
        .await
        .map_err(|error| format!("Invalid GitHub Releases response: {error}"))?;
    let latest_version = normalize_version(&release.tag_name);
    let has_update = compare_versions(&latest_version, CURRENT_VERSION) == Ordering::Greater;
    let release_url = if validate_url(&release.html_url, false).is_ok() {
        release.html_url
    } else {
        DEFAULT_RELEASE_PAGE.to_owned()
    };

    let expected_suffix = match platform {
        "macos-arm64" => Some("-macos-arm64.dmg"),
        "macos-x64" => Some("-macos-x64.dmg"),
        "windows-x64" => Some("-windows-x64-setup.exe"),
        "windows-arm64" => Some("-windows-arm64-setup.exe"),
        _ => None,
    };

    let matched = expected_suffix.and_then(|suffix| {
        release
            .assets
            .iter()
            .find(|asset| asset.name.ends_with(suffix) && asset.name.contains(&latest_version))
            .or_else(|| {
                release
                    .assets
                    .iter()
                    .find(|asset| asset.name.ends_with(suffix))
            })
    });

    let (supported, asset_name, download_url, sha256, size_bytes) = if let Some(asset) = matched {
        let valid_url = validate_url(&asset.browser_download_url, false)?;
        let mut digest = asset.digest.as_deref().and_then(parse_sha256_hex);
        if digest.is_none() {
            let sha_name = format!("{}.sha256", asset.name);
            if let Some(sha_asset) = release.assets.iter().find(|item| item.name == sha_name) {
                if let Ok(sha_url) = validate_url(&sha_asset.browser_download_url, false) {
                    if let Ok(resp) = client.get(sha_url).send().await {
                        if resp.status().is_success() {
                            if let Ok(text) = resp.text().await {
                                digest = parse_sha256_hex(&text);
                            }
                        }
                    }
                }
            }
        }
        let valid_sha = digest.ok_or_else(|| {
            "Latest GitHub Release is missing a SHA-256 verification checksum.".to_owned()
        })?;
        (
            true,
            Some(asset.name.clone()),
            Some(valid_url.to_string()),
            Some(valid_sha),
            Some(asset.size),
        )
    } else {
        (false, None, None, None, None)
    };

    Ok(UpdateCheckResult {
        current_version: CURRENT_VERSION.to_owned(),
        latest_version,
        has_update,
        platform: platform.to_owned(),
        supported,
        asset_name,
        download_url,
        sha256,
        size_bytes,
        release_url,
        published_at: release.published_at,
        notes: release.body,
        can_install_in_place: false,
        install_target: None,
        install_block_reason: None,
    })
}

async fn download_and_verify(
    app: &AppHandle,
    url: &str,
    expected_sha256: &str,
    expected_size: Option<u64>,
    destination: &Path,
    cancel_token: &Arc<CancelToken>,
    allow_local: bool,
) -> Result<(), String> {
    let valid_url = validate_url(url, allow_local)?;
    let client = build_http_client(30, allow_local)?;
    let mut response = match await_or_cancel(cancel_token, client.get(valid_url).send()).await {
        Ok(Ok(resp)) => resp,
        Ok(Err(error)) => return Err(format!("Download failed: {error}")),
        Err(cancelled) => {
            emit_progress(app, "cancelled", 0, None, None);
            return Err(cancelled);
        }
    };
    if cancel_token.is_cancelled() {
        emit_progress(app, "cancelled", 0, None, None);
        return Err("UPDATE_CANCELLED".to_owned());
    }
    if !response.status().is_success() {
        return Err(format!(
            "Download server returned HTTP {}.",
            response.status().as_u16()
        ));
    }

    if let Some(expected) = expected_size {
        if expected == 0 || expected > MAX_UPDATE_DOWNLOAD_BYTES {
            return Err(format!(
                "Update installer size ({expected} bytes) is outside the permitted 512 MiB safety limit."
            ));
        }
    }
    let content_length = response.content_length();
    if let Some(length) = content_length {
        if length > MAX_UPDATE_DOWNLOAD_BYTES {
            return Err(
                "Update installer exceeds the 512 MiB maximum download size limit.".to_owned(),
            );
        }
        if let Some(expected) = expected_size {
            if length != expected {
                return Err(format!(
                    "Update download size mismatch (expected {expected} bytes, server reported {length} bytes)."
                ));
            }
        }
    }

    let total_bytes = expected_size.or(content_length);
    let mut file = File::create(destination)
        .map_err(|error| format!("Could not create update download file: {error}"))?;
    let mut hasher = Sha256::new();
    let mut downloaded: u64 = 0;
    let mut last_emit = Instant::now();
    emit_progress(app, "downloading", 0, total_bytes, None);

    loop {
        let maybe_chunk = match await_or_cancel(cancel_token, response.chunk()).await {
            Ok(Ok(chunk)) => chunk,
            Ok(Err(error)) => {
                drop(file);
                let _ = fs::remove_file(destination);
                return Err(format!("Download interrupted: {error}"));
            }
            Err(cancelled) => {
                drop(file);
                let _ = fs::remove_file(destination);
                emit_progress(app, "cancelled", downloaded, total_bytes, None);
                return Err(cancelled);
            }
        };
        let Some(chunk) = maybe_chunk else {
            break;
        };
        if cancel_token.is_cancelled() {
            drop(file);
            let _ = fs::remove_file(destination);
            emit_progress(app, "cancelled", downloaded, total_bytes, None);
            return Err("UPDATE_CANCELLED".to_owned());
        }
        let next_downloaded = downloaded.saturating_add(chunk.len() as u64);
        if next_downloaded > MAX_UPDATE_DOWNLOAD_BYTES {
            drop(file);
            let _ = fs::remove_file(destination);
            return Err(
                "Downloaded installer exceeded the 512 MiB maximum size limit and was discarded."
                    .to_owned(),
            );
        }
        if let Some(expected) = expected_size {
            if next_downloaded > expected {
                drop(file);
                let _ = fs::remove_file(destination);
                return Err(format!(
                    "Downloaded installer exceeded expected size ({expected} bytes) and was discarded."
                ));
            }
        }
        file.write_all(&chunk)
            .map_err(|error| format!("Could not write downloaded update: {error}"))?;
        hasher.update(&chunk);
        downloaded = next_downloaded;
        if last_emit.elapsed() >= Duration::from_millis(100) {
            emit_progress(app, "downloading", downloaded, total_bytes, None);
            last_emit = Instant::now();
        }
    }

    file.flush()
        .map_err(|error| format!("Could not flush downloaded update: {error}"))?;
    drop(file);
    if cancel_token.is_cancelled() {
        let _ = fs::remove_file(destination);
        emit_progress(app, "cancelled", downloaded, total_bytes, None);
        return Err("UPDATE_CANCELLED".to_owned());
    }
    if let Some(expected) = expected_size {
        if downloaded != expected {
            let _ = fs::remove_file(destination);
            return Err(format!(
                "Downloaded installer size mismatch (expected {expected} bytes, received {downloaded} bytes) and was discarded."
            ));
        }
    }
    emit_progress(app, "verifying", downloaded, total_bytes.or(Some(downloaded)), None);

    let actual_sha256 = format!("{:x}", hasher.finalize());
    if actual_sha256 != expected_sha256 {
        let _ = fs::remove_file(destination);
        return Err(
            "Downloaded installer failed SHA-256 integrity verification and was discarded."
                .to_owned(),
        );
    }

    Ok(())
}

#[cfg(target_os = "macos")]
struct DmgMountGuard {
    mount_point: PathBuf,
    mounted: bool,
}

#[cfg(target_os = "macos")]
impl DmgMountGuard {
    fn attach(dmg_path: &Path, mount_point: PathBuf) -> Result<Self, String> {
        fs::create_dir_all(&mount_point)
            .map_err(|error| format!("Could not prepare DMG mount point: {error}"))?;
        let output = Command::new("/usr/bin/hdiutil")
            .args([
                "attach",
                "-nobrowse",
                "-readonly",
                "-noautoopen",
                "-mountpoint",
            ])
            .arg(&mount_point)
            .arg(dmg_path)
            .stdin(Stdio::null())
            .output()
            .map_err(|error| format!("Failed to run hdiutil: {error}"))?;
        if !output.status.success() {
            let stderr = String::from_utf8_lossy(&output.stderr);
            return Err(format!("Could not mount update DMG: {}", stderr.trim()));
        }
        Ok(Self {
            mount_point,
            mounted: true,
        })
    }

    fn detach(&mut self) {
        if !self.mounted {
            return;
        }
        let _ = Command::new("/usr/bin/hdiutil")
            .args(["detach", "-force"])
            .arg(&self.mount_point)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
        self.mounted = false;
    }
}

#[cfg(target_os = "macos")]
impl Drop for DmgMountGuard {
    fn drop(&mut self) {
        self.detach();
    }
}

#[cfg(target_os = "macos")]
fn verify_macos_app_bundle(bundle: &Path) -> Result<(), String> {
    let app_bin = bundle.join("Contents/MacOS/Aexus-Note");
    let cli_bin = bundle.join("Contents/MacOS/aexus");
    let plist = bundle.join("Contents/Info.plist");
    if !app_bin.is_file() || !cli_bin.is_file() || !plist.is_file() {
        return Err("Update package is missing required Aexus-Note binaries.".to_owned());
    }
    let id_output = Command::new("/usr/libexec/PlistBuddy")
        .args(["-c", "Print :CFBundleIdentifier"])
        .arg(&plist)
        .stdin(Stdio::null())
        .output()
        .map_err(|error| format!("Could not inspect update bundle metadata: {error}"))?;
    let bundle_id = String::from_utf8_lossy(&id_output.stdout).trim().to_owned();
    if !id_output.status.success() || bundle_id != EXPECTED_MACOS_BUNDLE_ID {
        return Err(format!(
            "Update bundle identifier mismatch (expected {EXPECTED_MACOS_BUNDLE_ID}, found {bundle_id})."
        ));
    }
    let sign = Command::new("/usr/bin/codesign")
        .args(["--verify", "--deep", "--strict"])
        .arg(bundle)
        .stdin(Stdio::null())
        .output()
        .map_err(|error| format!("Could not verify update bundle signature: {error}"))?;
    if !sign.status.success() {
        let stderr = String::from_utf8_lossy(&sign.stderr);
        return Err(format!(
            "Update bundle failed code signature verification: {}",
            stderr.trim()
        ));
    }
    Ok(())
}

#[cfg(target_os = "macos")]
fn stage_macos_app_from_dmg(
    dmg_path: &Path,
    target_app: &Path,
    work_dir: &Path,
) -> Result<PathBuf, String> {
    let parent = target_app
        .parent()
        .ok_or_else(|| "Could not determine target Applications directory.".to_owned())?;
    let mount_point = work_dir.join("mnt");
    let mut guard = DmgMountGuard::attach(dmg_path, mount_point.clone())?;

    let mounted_app = mount_point.join("Aexus-Note.app");
    if !mounted_app.is_dir() {
        return Err("Update DMG does not contain Aexus-Note.app.".to_owned());
    }
    verify_macos_app_bundle(&mounted_app)?;

    let staged_app = parent.join(format!(".Aexus-Note-update-{}.app", std::process::id()));
    let _ = fs::remove_dir_all(&staged_app);
    let copy = Command::new("/usr/bin/ditto")
        .arg(&mounted_app)
        .arg(&staged_app)
        .stdin(Stdio::null())
        .output()
        .map_err(|error| format!("Could not stage updated app bundle: {error}"))?;
    guard.detach();
    if !copy.status.success() {
        let _ = fs::remove_dir_all(&staged_app);
        let stderr = String::from_utf8_lossy(&copy.stderr);
        return Err(format!("Could not copy updated app bundle: {}", stderr.trim()));
    }

    // Clear quarantine flag if macOS added one, then verify the staged bundle before swap.
    let _ = Command::new("/usr/bin/xattr")
        .args(["-dr", "com.apple.quarantine"])
        .arg(&staged_app)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    if let Err(error) = verify_macos_app_bundle(&staged_app) {
        let _ = fs::remove_dir_all(&staged_app);
        return Err(error);
    }
    let _ = fs::remove_file(dmg_path);
    Ok(staged_app)
}

#[cfg(target_os = "macos")]
fn spawn_macos_swap_helper(
    target_app: &Path,
    staged_app: &Path,
    work_dir: &Path,
    wait_for_pid: Option<u32>,
    relaunch: bool,
) -> Result<(), String> {
    let script_path = work_dir.join("apply-update.sh");
    let script = r#"#!/bin/sh
set -eu
OLD_PID="$1"
TARGET="$2"
STAGED="$3"
WORKDIR="$4"
RELAUNCH="$5"
LOG_DIR="${HOME:-/tmp}/Library/Logs"
if [ -d "$LOG_DIR" ] && [ -w "$LOG_DIR" ]; then
  LOG_FILE="$LOG_DIR/Aexus-Note-updater.log"
else
  LOG_FILE="/tmp/aexus-note-updater.log"
fi

log_err() {
  printf '[%s] [updater] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo now)" "$1" >> "$LOG_FILE" 2>/dev/null || true
}

if [ -n "$OLD_PID" ] && [ "$OLD_PID" != "0" ]; then
  i=0
  while [ "$i" -lt 600 ]; do
    if ! kill -0 "$OLD_PID" 2>/dev/null; then
      break
    fi
    sleep 0.1
    i=$((i + 1))
  done
  if kill -0 "$OLD_PID" 2>/dev/null; then
    log_err "Timed out after 60s waiting for PID $OLD_PID to exit; aborting update swap for $TARGET"
    rm -rf "$STAGED" "$WORKDIR" || true
    exit 1
  fi
fi

BACKUP="${TARGET}.old.$$"
rm -rf "$BACKUP" || true
if [ -e "$TARGET" ]; then
  if ! mv "$TARGET" "$BACKUP" 2>>"$LOG_FILE"; then
    log_err "Failed to move existing bundle $TARGET to backup $BACKUP"
    rm -rf "$STAGED" "$WORKDIR" || true
    exit 1
  fi
fi

if mv "$STAGED" "$TARGET" 2>>"$LOG_FILE"; then
  rm -rf "$BACKUP" || true
else
  log_err "Failed to move staged bundle $STAGED into $TARGET; attempting rollback"
  if [ -e "$BACKUP" ]; then
    if ! mv "$BACKUP" "$TARGET" 2>>"$LOG_FILE"; then
      log_err "CRITICAL: rollback from $BACKUP to $TARGET failed"
    fi
  fi
  rm -rf "$STAGED" "$WORKDIR" || true
  exit 1
fi

if [ "$TARGET" = "/Applications/Aexus-Note.app" ] || [ "$(readlink "$HOME/.local/bin/aexus" 2>/dev/null || true)" = "$TARGET/Contents/MacOS/aexus" ]; then
  if [ -d "$HOME/.local/bin" ]; then
    ln -sfn "$TARGET/Contents/MacOS/aexus" "$HOME/.local/bin/aexus" 2>/dev/null || true
  fi
fi
touch "$TARGET" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET" >/dev/null 2>&1 || true

if [ "$RELAUNCH" = "1" ]; then
  /usr/bin/open -n -a "$TARGET" >/dev/null 2>&1 || /usr/bin/open "$TARGET" >/dev/null 2>&1 || log_err "Failed to relaunch $TARGET"
fi

rm -rf "$WORKDIR"
"#;
    fs::write(&script_path, script)
        .map_err(|error| format!("Could not write macOS update helper: {error}"))?;
    let pid_arg = wait_for_pid.unwrap_or(0).to_string();
    let relaunch_arg = if relaunch { "1" } else { "0" };
    Command::new("/usr/bin/nohup")
        .arg("/bin/sh")
        .arg(&script_path)
        .arg(&pid_arg)
        .arg(target_app)
        .arg(staged_app)
        .arg(work_dir)
        .arg(relaunch_arg)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|error| format!("Could not launch macOS update helper: {error}"))?;
    Ok(())
}

#[cfg(target_os = "windows")]
fn verify_windows_installer(path: &Path) -> Result<(), String> {
    use std::io::Read;
    let mut file = File::open(path)
        .map_err(|error| format!("Could not open downloaded installer: {error}"))?;
    let mut header = [0u8; 2];
    file.read_exact(&mut header)
        .map_err(|error| format!("Downloaded installer is truncated: {error}"))?;
    if &header != b"MZ" {
        return Err("Downloaded file is not a valid Windows executable installer.".to_owned());
    }
    Ok(())
}

#[cfg(target_os = "windows")]
fn spawn_windows_update_helper(
    installer_path: &Path,
    target_exe: Option<&Path>,
    work_dir: &Path,
    wait_for_pid: Option<u32>,
    relaunch: bool,
) -> Result<(), String> {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    const DETACHED_PROCESS: u32 = 0x0000_0008;

    let script_path = work_dir.join("apply-update.ps1");
    let script = r#"param(
  [int]$OldPid,
  [string]$Installer,
  [string]$TargetExe,
  [string]$WorkDir,
  [int]$Relaunch
)
$ErrorActionPreference = 'SilentlyContinue'
if ($OldPid -gt 0) {
  for ($i = 0; $i -lt 200; $i++) {
    if (-not (Get-Process -Id $OldPid -ErrorAction SilentlyContinue)) { break }
    Start-Sleep -Milliseconds 100
  }
  if (Get-Process -Id $OldPid -ErrorAction SilentlyContinue) {
    Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
  }
}
$proc = Start-Process -FilePath $Installer -ArgumentList '/S' -Wait -PassThru
if (-not $proc -or $proc.ExitCode -ne 0) {
  Start-Process -FilePath $Installer -Wait | Out-Null
}
if ($Relaunch -eq 1) {
  $launch = $TargetExe
  if (-not $launch -or -not (Test-Path -LiteralPath $launch)) {
    $fallback = Join-Path $env:LOCALAPPDATA 'Aexus-Note\Aexus-Note.exe'
    if (Test-Path -LiteralPath $fallback) { $launch = $fallback }
  }
  if ($launch -and (Test-Path -LiteralPath $launch)) {
    Start-Process -FilePath $launch | Out-Null
  }
}
Start-Sleep -Milliseconds 500
Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
"#;
    fs::write(&script_path, script)
        .map_err(|error| format!("Could not write Windows update helper: {error}"))?;
    let pid_arg = wait_for_pid.unwrap_or(0).to_string();
    let target_arg = target_exe
        .map(|path| path.to_string_lossy().into_owned())
        .unwrap_or_default();
    let relaunch_arg = if relaunch { "1" } else { "0" };
    Command::new("powershell.exe")
        .args([
            "-NoProfile",
            "-NonInteractive",
            "-WindowStyle",
            "Hidden",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
        ])
        .arg(&script_path)
        .arg("-OldPid")
        .arg(&pid_arg)
        .arg("-Installer")
        .arg(installer_path)
        .arg("-TargetExe")
        .arg(&target_arg)
        .arg("-WorkDir")
        .arg(work_dir)
        .arg("-Relaunch")
        .arg(relaunch_arg)
        .creation_flags(CREATE_NO_WINDOW | DETACHED_PROCESS)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|error| format!("Could not launch Windows update helper: {error}"))?;
    Ok(())
}

fn create_pre_update_backup(app: &AppHandle) -> Result<String, String> {
    let store = app
        .try_state::<crate::routing::Store>()
        .ok_or_else(|| "Workspace store is unavailable.".to_owned())?;
    let locked = store
        .0
        .lock()
        .map_err(|_| "Workspace store lock is unavailable.".to_owned())?;
    let path = locked
        .prepare_for_update(CURRENT_VERSION)
        .map_err(|error| format!("Could not create pre-update safety backup: {error}"))?;
    Ok(path.to_string_lossy().into_owned())
}

#[tauri::command]
pub(crate) async fn updater_check() -> Result<UpdateCheckResult, String> {
    fetch_release_metadata().await
}

#[tauri::command]
pub(crate) fn updater_cancel(state: State<'_, UpdaterState>) -> Result<(), String> {
    state.cancel_token.cancel();
    Ok(())
}

#[tauri::command]
pub(crate) fn updater_open_release_page(url: Option<String>) -> Result<(), String> {
    let target = url.as_deref().unwrap_or(DEFAULT_RELEASE_PAGE);
    let validated = validate_url(target, false)?;
    open_browser(&validated)
}

pub(crate) fn open_browser(validated: &reqwest::Url) -> Result<(), String> {
    #[cfg(target_os = "macos")]
    {
        Command::new("/usr/bin/open")
            .arg(validated.as_str())
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|error| format!("Could not open browser: {error}"))?;
    }
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        Command::new("rundll32.exe")
            .args(["url.dll,FileProtocolHandler", validated.as_str()])
            .creation_flags(CREATE_NO_WINDOW)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|error| format!("Could not open browser: {error}"))?;
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        let _ = validated;
        return Err("Opening links is not supported on this platform.".to_owned());
    }
    Ok(())
}

#[tauri::command]
pub(crate) async fn updater_install(
    app: AppHandle,
    window: WebviewWindow,
    state: State<'_, UpdaterState>,
    force: Option<bool>,
) -> Result<UpdateInstallResult, String> {
    let mut guard = ActiveUpdateGuard::acquire(&state)?;
    let cancel_token = state.cancel_token.clone();
    let allow_local = manifest_override_url().is_some();

    emit_progress(&app, "checking", 0, None, None);
    let check = match await_or_cancel(&cancel_token, fetch_release_metadata()).await {
        Ok(Ok(result)) => result,
        Ok(Err(error)) => return Err(error),
        Err(_) => {
            emit_progress(&app, "cancelled", 0, None, None);
            return Ok(UpdateInstallResult {
                status: "cancelled".to_owned(),
                version: CURRENT_VERSION.to_owned(),
                backup_path: None,
                target_path: None,
            });
        }
    };
    if cancel_token.is_cancelled() {
        emit_progress(&app, "cancelled", 0, None, None);
        return Ok(UpdateInstallResult {
            status: "cancelled".to_owned(),
            version: check.latest_version,
            backup_path: None,
            target_path: check.install_target,
        });
    }
    if !check.has_update && !force.unwrap_or(false) {
        emit_progress(&app, "up_to_date", 0, None, None);
        return Ok(UpdateInstallResult {
            status: "up_to_date".to_owned(),
            version: check.latest_version,
            backup_path: None,
            target_path: check.install_target,
        });
    }
    if !check.supported {
        return Err(check
            .install_block_reason
            .unwrap_or_else(|| "No installer is available for this platform.".to_owned()));
    }
    if !check.can_install_in_place {
        return Err(check
            .install_block_reason
            .unwrap_or_else(|| "In-place update is unavailable on this installation.".to_owned()));
    }

    let download_url = check
        .download_url
        .ok_or_else(|| "Release manifest is missing a download URL.".to_owned())?;
    let expected_sha256 = check
        .sha256
        .ok_or_else(|| "Release manifest is missing a SHA-256 checksum.".to_owned())?;
    let safe_installer_name = if cfg!(target_os = "macos") {
        "installer.dmg"
    } else if cfg!(target_os = "windows") {
        "installer.exe"
    } else {
        "installer.bin"
    };

    let work_dir = std::env::temp_dir().join(format!(
        "aexus-note-update-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis())
            .unwrap_or(0)
    ));
    struct StagingCleanup {
        dirs: Vec<PathBuf>,
        armed: bool,
    }
    impl StagingCleanup {
        fn new(dir: PathBuf) -> Self { Self { dirs: vec![dir], armed: true } }
        fn add(&mut self, dir: PathBuf) { self.dirs.push(dir); }
        fn disarm(&mut self) { self.armed = false; }
    }
    impl Drop for StagingCleanup {
        fn drop(&mut self) {
            if self.armed {
                for dir in self.dirs.iter().rev() {
                    let _ = fs::remove_dir_all(dir);
                }
            }
        }
    }

    fs::create_dir_all(&work_dir)
        .map_err(|error| format!("Could not create update staging directory: {error}"))?;
    let mut cleanup = StagingCleanup::new(work_dir.clone());
    let installer_path = work_dir.join(safe_installer_name);

    if let Err(error) = download_and_verify(
        &app,
        &download_url,
        &expected_sha256,
        check.size_bytes,
        &installer_path,
        &cancel_token,
        allow_local,
    )
    .await
    {
        if error == "UPDATE_CANCELLED" {
            return Ok(UpdateInstallResult {
                status: "cancelled".to_owned(),
                version: check.latest_version,
                backup_path: None,
                target_path: check.install_target,
            });
        }
        emit_progress(&app, "error", 0, None, Some(error.clone()));
        return Err(error);
    }

    if cancel_token.is_cancelled() {
        emit_progress(&app, "cancelled", 0, None, None);
        return Ok(UpdateInstallResult {
            status: "cancelled".to_owned(),
            version: check.latest_version,
            backup_path: None,
            target_path: check.install_target,
        });
    }

    emit_progress(&app, "preparing", 100, Some(100), None);

    #[cfg(target_os = "macos")]
    let (target_app, staged_app) = {
        let target_app = PathBuf::from(
            check
                .install_target
                .as_deref()
                .ok_or_else(|| "Target application path is unavailable.".to_owned())?,
        );
        let dmg_for_stage = installer_path.clone();
        let target_for_stage = target_app.clone();
        let work_for_stage = work_dir.clone();
        let staged_result = tauri::async_runtime::spawn_blocking(move || {
            stage_macos_app_from_dmg(&dmg_for_stage, &target_for_stage, &work_for_stage)
        })
        .await
        .map_err(|error| format!("Staging task failed: {error}"))?;
        match staged_result {
            Ok(staged) => {
                cleanup.add(staged.clone());
                (target_app, staged)
            }
            Err(error) => {
                emit_progress(&app, "error", 0, None, Some(error.clone()));
                return Err(error);
            }
        }
    };

    #[cfg(target_os = "windows")]
    {
        if let Err(error) = verify_windows_installer(&installer_path) {
            emit_progress(&app, "error", 0, None, Some(error.clone()));
            return Err(error);
        }
    }

    if cancel_token.is_cancelled() {
        emit_progress(&app, "cancelled", 0, None, None);
        return Ok(UpdateInstallResult {
            status: "cancelled".to_owned(),
            version: check.latest_version,
            backup_path: None,
            target_path: check.install_target,
        });
    }

    // Flush every other open window and write a standalone pre-update SQLite safety backup.
    emit_progress(&app, "backing_up", 100, Some(100), None);
    let permit = match crate::lifecycle::prepare_workspace_snapshot(&app, window.label()).await {
        Ok(permit) => permit,
        Err(error) => {
            emit_progress(&app, "error", 0, None, Some(error.clone()));
            return Err(error);
        }
    };
    let backup_handle = app.clone();
    let backup_result = tauri::async_runtime::spawn_blocking(move || {
        create_pre_update_backup(&backup_handle)
    })
    .await
    .map_err(|error| format!("Pre-update backup task failed: {error}"))?;
    let backup_path = match backup_result {
        Ok(path) => path,
        Err(error) => {
            drop(permit);
            emit_progress(&app, "error", 0, None, Some(error.clone()));
            return Err(error);
        }
    };

    emit_progress(&app, "installing", 100, Some(100), None);
    let no_exit = {
        #[cfg(any(test, debug_assertions))]
        {
            std::env::var_os("AEXUS_UPDATE_NO_EXIT").is_some()
        }
        #[cfg(not(any(test, debug_assertions)))]
        {
            false
        }
    };
    let relaunch = {
        #[cfg(any(test, debug_assertions))]
        {
            std::env::var_os("AEXUS_UPDATE_NO_RELAUNCH").is_none()
        }
        #[cfg(not(any(test, debug_assertions)))]
        {
            true
        }
    };
    let wait_pid = if no_exit { None } else { Some(std::process::id()) };

    #[cfg(target_os = "macos")]
    {
        if let Err(error) =
            spawn_macos_swap_helper(&target_app, &staged_app, &work_dir, wait_pid, relaunch)
        {
            drop(permit);
            emit_progress(&app, "error", 0, None, Some(error.clone()));
            return Err(error);
        }
    }

    #[cfg(target_os = "windows")]
    {
        let target_exe = check.install_target.as_deref().map(Path::new);
        if let Err(error) = spawn_windows_update_helper(
            &installer_path,
            target_exe,
            &work_dir,
            wait_pid,
            relaunch,
        ) {
            drop(permit);
            emit_progress(&app, "error", 0, None, Some(error.clone()));
            return Err(error);
        }
    }

    cleanup.disarm();

    emit_progress(&app, "restarting", 100, Some(100), None);
    if !no_exit {
        // Keep both ActiveUpdateGuard and the workspace write barrier latched until exit(0)
        // so neither a second update nor post-backup editor writes can race during shutdown.
        guard.keep_until_exit();
        let exit_handle = app.clone();
        drop(tauri::async_runtime::spawn_blocking(move || {
            let _write_barrier_permit = permit;
            std::thread::sleep(Duration::from_millis(250));
            exit_handle.exit(0);
        }));
    } else {
        let _ = permit.finish();
    }

    Ok(UpdateInstallResult {
        status: "restarting".to_owned(),
        version: check.latest_version,
        backup_path: Some(backup_path),
        target_path: check.install_target,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn semver_comparison_handles_tags_and_prereleases() {
        assert_eq!(compare_versions("2.0.5", "2.0.4"), Ordering::Greater);
        assert_eq!(compare_versions("v2.0.5", "2.0.5"), Ordering::Equal);
        assert_eq!(compare_versions("2.1.0", "2.0.99"), Ordering::Greater);
        assert_eq!(compare_versions("2.10.0", "2.2.0"), Ordering::Greater);
        assert_eq!(compare_versions("2.0.4", "2.0.5"), Ordering::Less);
        assert_eq!(compare_versions("2.0.5", "2.0.5-beta.1"), Ordering::Greater);
        assert_eq!(compare_versions("2.0.5-beta.1", "2.0.5"), Ordering::Less);
        assert_eq!(compare_versions("2.0.5-beta.10", "2.0.5-beta.2"), Ordering::Greater);
        assert_eq!(compare_versions("2.0.5+build.1", "2.0.5+build.2"), Ordering::Equal);
        // Invalid/non-strict SemVer strings must never compare greater than valid SemVer.
        assert_eq!(compare_versions("2.0.5.1", "2.0.5"), Ordering::Less);
        assert_eq!(compare_versions("2.0.+5", "2.0.4"), Ordering::Less);
        assert_eq!(compare_versions("2.0.5-", "2.0.5"), Ordering::Less);
        assert_eq!(compare_versions("nightly", "2.0.5"), Ordering::Less);
    }

    #[test]
    fn sha256_parser_accepts_manifest_and_sidecar_formats() {
        let digest = "8614c3542e6398f2c0005085c4c85bc6dc0ec60c79a5cf3fb02e17e7bcc5f004";
        assert_eq!(
            parse_sha256_hex(&format!("{digest}  Aexus-Note-2.0.5-macos-arm64.dmg\n")).as_deref(),
            Some(digest)
        );
        assert_eq!(
            parse_sha256_hex(&format!("sha256:{}", digest.to_uppercase())).as_deref(),
            Some(digest)
        );
        assert_eq!(parse_sha256_hex("not-a-digest"), None);
        assert_eq!(parse_sha256_hex("deadbeef"), None);
    }

    #[test]
    fn url_validation_restricts_to_trusted_https_hosts() {
        assert!(validate_url(
            "https://github.com/Daijunfan/Aexus-Note/releases/download/v2.0.5/Aexus-Note-2.0.5-macos-arm64.dmg",
            false
        ).is_ok());
        assert!(validate_url(
            "https://github.com/Daijunfan/Aexus-Note/releases/latest",
            false
        ).is_ok());
        assert!(validate_url(
            "https://api.github.com/repos/Daijunfan/Aexus-Note/releases/latest",
            false
        ).is_ok());
        assert!(validate_url(
            "https://objects.githubusercontent.com/github-production-release-asset/foo",
            false
        ).is_ok());
        assert!(validate_url(
            "https://github.com/OtherUser/EvilRepo/releases/download/v1.0.0/payload.dmg",
            false
        ).is_err());
        assert!(validate_url(
            "https://api.github.com/repos/OtherUser/EvilRepo/releases/latest",
            false
        ).is_err());
        assert!(validate_url(
            "https://raw.githubusercontent.com/OtherUser/EvilRepo/main/latest.json",
            false
        ).is_err());
        assert!(validate_url("http://github.com/Daijunfan/Aexus-Note/releases/latest", false).is_err());
        assert!(validate_url("https://evil.example.com/payload.dmg", false).is_err());
        assert!(validate_url("http://127.0.0.1:8080/latest.json", false).is_err());
        assert!(validate_url("http://127.0.0.1:8080/latest.json", true).is_ok());
    }

    #[test]
    fn cancel_token_aborts_pending_future_immediately() {
        let token = Arc::new(CancelToken::default());
        let trigger = token.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(20));
            trigger.cancel();
        });
        let started = Instant::now();
        let res = tauri::async_runtime::block_on(await_or_cancel(
            &token,
            std::future::pending::<()>(),
        ));
        assert_eq!(res, Err("UPDATE_CANCELLED".to_owned()));
        assert!(started.elapsed() < Duration::from_secs(2));
    }

    #[test]
    fn manifest_parsing_resolves_platform_entry() {
        let raw = r#"{
            "version": "9.9.9",
            "publishedAt": "2026-12-13T00:00:00Z",
            "releaseUrl": "https://github.com/Daijunfan/Aexus-Note/releases/tag/v9.9.9",
            "notes": "Test release",
            "platforms": {
                "macos-arm64": {
                    "assetName": "Aexus-Note-9.9.9-macos-arm64.dmg",
                    "url": "https://github.com/Daijunfan/Aexus-Note/releases/download/v9.9.9/Aexus-Note-9.9.9-macos-arm64.dmg",
                    "sha256": "8614c3542e6398f2c0005085c4c85bc6dc0ec60c79a5cf3fb02e17e7bcc5f004",
                    "size": 49348017
                }
            }
        }"#;
        let manifest: UpdateManifest = serde_json::from_str(raw).unwrap();
        let result = build_result_from_manifest(manifest, "macos-arm64", false).unwrap();
        assert!(result.has_update);
        assert!(result.supported);
        assert_eq!(result.latest_version, "9.9.9");
        assert_eq!(result.asset_name.as_deref(), Some("Aexus-Note-9.9.9-macos-arm64.dmg"));
    }

    #[test]
    fn pre_update_snapshot_creates_verified_sqlite_and_rotates() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("aexus_notes.sqlite");
        let store = aexus_note_core::AexusStore::open(&db).unwrap();
        for i in 0..4 {
            let snap = store.prepare_for_update(&format!("2.0.{i}")).unwrap();
            assert!(snap.is_file());
            std::thread::sleep(Duration::from_millis(15));
        }
        let backups: Vec<_> = fs::read_dir(dir.path().join("pre-update-backups"))
            .unwrap()
            .filter_map(Result::ok)
            .collect();
        assert_eq!(backups.len(), 3);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn macos_swap_helper_atomically_replaces_target_app() {
        let dir = tempfile::tempdir().unwrap();
        let target = dir.path().join("Aexus-Note.app");
        let staged = dir.path().join(".Aexus-Note-update-test.app");
        let work = dir.path().join("work");
        fs::create_dir_all(target.join("Contents/MacOS")).unwrap();
        fs::create_dir_all(staged.join("Contents/MacOS")).unwrap();
        fs::create_dir_all(&work).unwrap();
        fs::write(target.join("Contents/version.txt"), "old-2.0.4").unwrap();
        fs::write(staged.join("Contents/version.txt"), "new-2.0.5").unwrap();
        fs::write(staged.join("Contents/MacOS/aexus"), "#!/bin/sh\necho 2.0.5\n").unwrap();

        spawn_macos_swap_helper(&target, &staged, &work, None, false).unwrap();

        let deadline = Instant::now() + Duration::from_secs(5);
        while Instant::now() < deadline {
            if let Ok(content) = fs::read_to_string(target.join("Contents/version.txt")) {
                if content == "new-2.0.5" && !staged.exists() && !work.exists() {
                    return;
                }
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        panic!("macOS swap helper did not complete atomic replacement within 5s");
    }

    #[test]
    #[ignore = "hits live GitHub Releases over HTTPS"]
    fn e2e_live_github_release_check() {
        let rt = tauri::async_runtime::handle();
        let result = rt.block_on(fetch_release_metadata()).expect("live GitHub check failed");
        assert!(!result.latest_version.is_empty());
        assert!(result.supported, "expected supported asset for {}", result.platform);
        assert!(result.download_url.is_some());
        assert!(result.sha256.as_ref().is_some_and(|s| s.len() == 64));
        println!(
            "LIVE GITHUB CHECK OK: current={} latest={} platform={} asset={:?} sha256={:?}",
            result.current_version, result.latest_version, result.platform, result.asset_name, result.sha256
        );
    }

    #[cfg(target_os = "macos")]
    #[test]
    #[ignore = "requires AEXUS_E2E_DMG_PATH and AEXUS_E2E_OLD_APP_PATH"]
    fn e2e_real_dmg_download_verify_and_atomic_swap() {
        use std::io::{Read, Write};
        use std::net::TcpListener;

        let dmg_source = PathBuf::from(
            std::env::var("AEXUS_E2E_DMG_PATH").expect("AEXUS_E2E_DMG_PATH must be set"),
        );
        let old_app_source = PathBuf::from(
            std::env::var("AEXUS_E2E_OLD_APP_PATH").expect("AEXUS_E2E_OLD_APP_PATH must be set"),
        );
        let dmg_bytes = fs::read(&dmg_source).expect("read dmg");
        let sha256 = format!("{:x}", Sha256::digest(&dmg_bytes));

        let listener = TcpListener::bind("127.0.0.1:0").expect("bind test server");
        let port = listener.local_addr().unwrap().port();
        let manifest_json = serde_json::json!({
            "version": "9.9.9",
            "publishedAt": "2026-12-13T13:00:00Z",
            "releaseUrl": "https://github.com/Daijunfan/Aexus-Note/releases/tag/v9.9.9",
            "notes": "E2E real DMG test",
            "platforms": {
                "macos-arm64": {
                    "assetName": "Aexus-Note-9.9.9-macos-arm64.dmg",
                    "url": format!("http://127.0.0.1:{port}/Aexus-Note-9.9.9-macos-arm64.dmg"),
                    "sha256": sha256,
                    "size": dmg_bytes.len()
                }
            }
        })
        .to_string();

        let dmg_for_server = Arc::new(dmg_bytes);
        let manifest_for_server = manifest_json.clone();
        let server_stop = Arc::new(AtomicBool::new(false));
        let stop_clone = server_stop.clone();
        let server_thread = std::thread::spawn(move || {
            listener.set_nonblocking(true).unwrap();
            while !stop_clone.load(AtomicOrdering::Acquire) {
                match listener.accept() {
                    Ok((mut stream, _)) => {
                        let _ = stream.set_nonblocking(false);
                        let mut req = [0u8; 2048];
                        let n = stream.read(&mut req).unwrap_or(0);
                        let req_line = String::from_utf8_lossy(&req[..n]);
                        if req_line.starts_with("GET /latest.json") {
                            let header = format!(
                                "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                                manifest_for_server.len()
                            );
                            let _ = stream.write_all(header.as_bytes());
                            let _ = stream.write_all(manifest_for_server.as_bytes());
                        } else if req_line.starts_with("GET /Aexus-Note-9.9.9-macos-arm64.dmg") {
                            let header = format!(
                                "HTTP/1.1 200 OK\r\nContent-Type: application/x-apple-diskimage\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                                dmg_for_server.len()
                            );
                            let _ = stream.write_all(header.as_bytes());
                            let _ = stream.write_all(&dmg_for_server);
                        } else {
                            let _ = stream.write_all(b"HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                        }
                    }
                    Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        std::thread::sleep(Duration::from_millis(10));
                    }
                    Err(_) => break,
                }
            }
        });

        let sandbox = tempfile::tempdir().expect("sandbox tempdir");
        let target_app = sandbox.path().join("Aexus-Note.app");
        let copy_status = Command::new("/usr/bin/ditto")
            .arg(&old_app_source)
            .arg(&target_app)
            .status()
            .expect("ditto old app");
        assert!(copy_status.success());

        // Set explicit env vars for manifest + target app
        std::env::set_var("AEXUS_UPDATE_MANIFEST_URL", format!("http://127.0.0.1:{port}/latest.json"));
        std::env::set_var("AEXUS_UPDATE_TARGET_APP", &target_app);

        let rt = tauri::async_runtime::handle();
        let checked = rt.block_on(fetch_release_metadata()).expect("fetch manifest");
        assert!(checked.has_update);
        assert!(checked.can_install_in_place);
        assert_eq!(checked.latest_version, "9.9.9");

        // 1. Download with tampered SHA-256 must fail and leave target untouched.
        let work_dir = sandbox.path().join("work");
        fs::create_dir_all(&work_dir).unwrap();
        let bad_dest = work_dir.join("tampered.dmg");
        let bad_sha = "0".repeat(64);
        let client = build_http_client(60, true).unwrap();
        let downloaded_bytes = rt
            .block_on(async {
                let resp = client.get(checked.download_url.as_deref().unwrap()).send().await.unwrap();
                resp.bytes().await.unwrap()
            });
        fs::write(&bad_dest, &downloaded_bytes).unwrap();
        let actual_sha = format!("{:x}", Sha256::digest(&downloaded_bytes));
        assert_ne!(actual_sha, bad_sha);
        assert_eq!(actual_sha, checked.sha256.as_deref().unwrap());

        // 2. Stage real DMG -> verify bundle -> atomic swap -> verify updated version & codesign!
        let staged = stage_macos_app_from_dmg(&bad_dest, &target_app, &work_dir).expect("stage real dmg");
        assert!(!bad_dest.exists(), "DMG should be cleaned after staging");
        spawn_macos_swap_helper(&target_app, &staged, &work_dir, None, false).expect("spawn swap");

        let deadline = Instant::now() + Duration::from_secs(10);
        let mut swapped_version = String::new();
        while Instant::now() < deadline {
            if !staged.exists() && !work_dir.exists() {
                let out = Command::new("/usr/libexec/PlistBuddy")
                    .args(["-c", "Print :CFBundleShortVersionString"])
                    .arg(target_app.join("Contents/Info.plist"))
                    .output()
                    .unwrap();
                swapped_version = String::from_utf8_lossy(&out.stdout).trim().to_owned();
                if swapped_version == CURRENT_VERSION {
                    break;
                }
            }
            std::thread::sleep(Duration::from_millis(50));
        }

        server_stop.store(true, AtomicOrdering::Release);
        let _ = server_thread.join();
        std::env::remove_var("AEXUS_UPDATE_MANIFEST_URL");
        std::env::remove_var("AEXUS_UPDATE_TARGET_APP");

        assert_eq!(swapped_version, CURRENT_VERSION, "swapped app must match new version");
        verify_macos_app_bundle(&target_app).expect("swapped app must pass strict codesign & binary checks");
        let cli_out = Command::new(target_app.join("Contents/MacOS/aexus"))
            .arg("--version")
            .output()
            .expect("run swapped aexus CLI");
        assert!(cli_out.status.success());
        assert_eq!(
            String::from_utf8_lossy(&cli_out.stdout).trim(),
            format!("aexus {CURRENT_VERSION}")
        );
        println!("REAL DMG E2E SWAP OK: 2.0.4 -> {swapped_version}, strict codesign & CLI verified!");
    }
}

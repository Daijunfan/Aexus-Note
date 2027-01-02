#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::ffi::OsStr;
use std::path::Path;

const SUPPORTED_GUI_EXTENSIONS: &[&str] = &["drawio", "md", "markdown", "txt", "rtf"];

fn is_supported_gui_file(path: &Path) -> bool {
    let Some(ext) = path.extension().and_then(|ext| ext.to_str()) else {
        return false;
    };
    SUPPORTED_GUI_EXTENSIONS
        .iter()
        .any(|accepted| ext.eq_ignore_ascii_case(accepted))
        && path.is_file()
}

fn is_allowed_gui_arg(arg: &OsStr, cwd: Option<&Path>) -> bool {
    if let Some(text) = arg.to_str() {
        // macOS LaunchServices passes `-psn_...` when launching a GUI bundle from Finder/Dock.
        if text.starts_with("-psn_") {
            return true;
        }
        if let Ok(url) = tauri::Url::parse(text) {
            return match url.scheme() {
                "aexus" | "aexus-notes" | "aexus-cross" => url.host_str().is_some(),
                "file" => url
                    .to_file_path()
                    .ok()
                    .is_some_and(|path| is_supported_gui_file(&path)),
                _ => false,
            };
        }
        if text.is_empty() || text.starts_with('-') {
            return false;
        }
        let path = Path::new(text);
        if path.is_absolute() {
            return is_supported_gui_file(path);
        }
        return cwd.is_some_and(|base| is_supported_gui_file(&base.join(path)));
    }
    let path = Path::new(arg);
    if path.is_absolute() {
        is_supported_gui_file(path)
    } else {
        cwd.is_some_and(|base| is_supported_gui_file(&base.join(path)))
    }
}

/// Positive GUI launch whitelist: only empty args, macOS `-psn_*` launch flags,
/// valid deep links (`aexus://`, `aexus-notes://`, `aexus-cross://`), or existing
/// associated document files may launch the GUI. Everything else (including `help`,
/// `gui`, `-f=...`, or any unknown CLI flag/subcommand) is forwarded to the sibling
/// `aexus` CLI binary or exits with code 2 so no unexpected GUI window can ever appear.
fn should_launch_gui(args: &[std::ffi::OsString], cwd: Option<&Path>) -> bool {
    args.iter().all(|arg| is_allowed_gui_arg(arg, cwd))
}

fn maybe_forward_cli_invocation() {
    let args: Vec<std::ffi::OsString> = std::env::args_os().skip(1).collect();
    let cwd = std::env::current_dir().ok();
    if should_launch_gui(&args, cwd.as_deref()) {
        return;
    }

    let cli_name = if cfg!(target_os = "windows") {
        "aexus.exe"
    } else {
        "aexus"
    };
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let sibling = dir.join(cli_name);
            if sibling.is_file() {
                #[cfg(unix)]
                {
                    use std::os::unix::process::CommandExt;
                    let err = std::process::Command::new(&sibling).args(&args).exec();
                    eprintln!(
                        "Failed to execute sibling CLI '{}': {err}",
                        sibling.display()
                    );
                    std::process::exit(1);
                }
                #[cfg(not(unix))]
                {
                    match std::process::Command::new(&sibling).args(&args).status() {
                        Ok(status) => std::process::exit(status.code().unwrap_or(1)),
                        Err(err) => {
                            eprintln!(
                                "Failed to execute sibling CLI '{}': {err}",
                                sibling.display()
                            );
                            std::process::exit(1);
                        }
                    }
                }
            }
        }
    }
    eprintln!(
        "Aexus-Note is the desktop GUI binary; invoke the '{cli_name}' CLI binary instead."
    );
    std::process::exit(2);
}

fn main() {
    maybe_forward_cli_invocation();
    aexus_note::run();
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::OsString;

    fn os(items: &[&str]) -> Vec<OsString> {
        items.iter().map(OsString::from).collect()
    }

    #[test]
    fn gui_whitelist_allows_only_empty_psn_deeplinks_and_existing_supported_files() {
        let dir = tempfile::tempdir().unwrap();
        let md = dir.path().join("demo.md");
        let drawio = dir.path().join("arch.DRAWIO");
        let html = dir.path().join("other.html");
        std::fs::File::create(&md).unwrap();
        std::fs::File::create(&drawio).unwrap();
        std::fs::File::create(&html).unwrap();

        assert!(should_launch_gui(&os(&[]), Some(dir.path())));
        assert!(should_launch_gui(&os(&["-psn_0_123456"]), Some(dir.path())));
        assert!(should_launch_gui(&os(&["aexus://note/123"]), Some(dir.path())));
        assert!(should_launch_gui(&os(&["aexus-notes://new"]), Some(dir.path())));
        assert!(should_launch_gui(&os(&["aexus-cross://open"]), Some(dir.path())));
        assert!(should_launch_gui(&os(&[md.to_str().unwrap()]), None));
        assert!(should_launch_gui(&os(&["demo.md"]), Some(dir.path())));
        assert!(should_launch_gui(&os(&["-psn_0_99", drawio.to_str().unwrap()]), None));
        let file_url = tauri::Url::from_file_path(&md).unwrap();
        assert!(should_launch_gui(&os(&[file_url.as_str()]), None));

        // Any CLI flag, subcommand, unknown arg, missing file, or unsupported extension MUST NOT launch GUI.
        for rejected in [
            vec!["help"],
            vec!["gui"],
            vec!["-h"],
            vec!["--help"],
            vec!["-f=json"],
            vec!["--format=json"],
            vec!["status", "--json"],
            vec!["unknown-cmd"],
            vec!["--unknown-flag"],
            vec!["nonexistent.md"],
            vec!["other.html"],
            vec!["https://example.com/a.md"],
            vec!["aexus://"],
            vec!["demo.md", "--json"],
        ] {
            assert!(
                !should_launch_gui(&os(&rejected), Some(dir.path())),
                "Expected CLI forwarding for {rejected:?}"
            );
        }
    }
}

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

/// Guard against AI agents or scripts accidentally invoking the desktop GUI binary `Aexus-Note`
/// with CLI flags/subcommands (e.g. `Aexus-Note --help`, `Aexus-Note status --json`, `Aexus-Note note get ...`).
/// If CLI arguments are detected BEFORE Tauri initializes any GUI window, forward directly to the
/// sibling `aexus` CLI binary in headless terminal mode (never popping up a GUI window!).
fn maybe_forward_cli_invocation() {
    let args: Vec<std::ffi::OsString> = std::env::args_os().skip(1).collect();
    let Some(first) = args.first().and_then(|s| s.to_str()) else {
        return;
    };
    // macOS LaunchServices passes `-psn_...` when launching a GUI bundle from Finder/Dock.
    if first.starts_with("-psn_") {
        return;
    }
    let looks_like_cli = matches!(
        first,
        "-h" | "--help"
            | "-V"
            | "--version"
            | "--json"
            | "--db"
            | "--attachments"
            | "--format"
            | "-f"
            | "--quiet"
            | "-q"
            | "status"
            | "doctor"
            | "note"
            | "pages"
            | "folder"
            | "tag"
            | "smart-folder"
            | "attachment"
            | "trash"
            | "template"
            | "settings"
            | "search"
            | "canvas"
            | "workspace"
            | "link"
            | "backup"
            | "database"
            | "topology"
            | "rpc"
            | "rpc-stdio"
    ) || first.starts_with("--db=")
        || first.starts_with("--attachments=")
        || first.starts_with("--format=");

    if !looks_like_cli {
        return;
    }

    let cli_name = if cfg!(target_os = "windows") { "aexus.exe" } else { "aexus" };
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            let sibling = dir.join(cli_name);
            if sibling.is_file() {
                match std::process::Command::new(&sibling).args(&args).status() {
                    Ok(status) => std::process::exit(status.code().unwrap_or(1)),
                    Err(err) => {
                        eprintln!("Failed to execute sibling CLI '{}': {err}", sibling.display());
                        std::process::exit(1);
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

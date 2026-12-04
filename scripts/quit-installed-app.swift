import AppKit
import Darwin
import Foundation

// Installer-only helper: no activation, AppleScript, name-wide process kill, or
// force-kill fallback. A refusal to save/terminate aborts bundle replacement.
let rawArguments = Array(CommandLine.arguments.dropFirst())
let removeAfterQuiescence = rawArguments.first == "--remove"
let arguments = removeAfterQuiescence ? Array(rawArguments.dropFirst()) : rawArguments
guard !arguments.isEmpty && arguments.allSatisfy({ $0.hasPrefix("/") && $0 != "/" }) else {
    fputs("error: supply exact absolute replacement/cleanup paths (optional first flag: --remove)\n", stderr)
    exit(2)
}

// Canonicalize parents but preserve the final component: deleting a symlink
// unlinks the symlink, and must not authorize quitting/removing its target.
let orderedPaths = arguments.map { raw in
    let url = URL(fileURLWithPath: raw).standardizedFileURL
    return url.deletingLastPathComponent().resolvingSymlinksInPath()
        .appendingPathComponent(url.lastPathComponent).path
}
let allowedPaths = Set(orderedPaths)

@MainActor
func isAllowed(_ app: NSRunningApplication) -> Bool {
    guard app.bundleIdentifier == "com.aexus.notes", let url = app.bundleURL else { return false }
    return allowedPaths.contains(url.standardizedFileURL.resolvingSymlinksInPath().path)
}

@MainActor
func applicationsAtRisk(under root: String? = nil) -> [NSRunningApplication] {
    let roots = root.map { [$0] } ?? Array(allowedPaths)
    return NSWorkspace.shared.runningApplications.filter { app in
        guard !app.isTerminated, let url = app.bundleURL else { return false }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return roots.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}

@MainActor
func rejectUnlistedApplications() {
    let unexpected = applicationsAtRisk().filter { !isAllowed($0) }
    guard unexpected.isEmpty else {
        let details = unexpected.map {
            "\($0.processIdentifier): \($0.bundleURL?.path ?? "<unknown>") [\($0.bundleIdentifier ?? "<unknown>")]"
        }.joined(separator: "; ")
        fputs("error: cleanup contains a running bundle outside the exact Aexus candidate set; no unrelated process will be signalled: \(details)\n", stderr)
        exit(1)
    }
}

@MainActor
func remaining() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.aexus.notes")
        .filter { !$0.isTerminated && isAllowed($0) }
}

@MainActor
func awaitExit(seconds: TimeInterval) {
    let deadline = Date().addingTimeInterval(seconds)
    while !remaining().isEmpty && Date() < deadline {
        RunLoop.current.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.1)))
    }
}


precondition(Thread.isMainThread, "Installer entry must run on the main thread")
MainActor.assumeIsolated {
    rejectUnlistedApplications()
    let initial = remaining()
    for app in initial { _ = app.terminate() }
    if !initial.isEmpty { awaitExit(seconds: 4) }
    
    for app in remaining() {
        // Re-resolve the PID immediately before signalling to avoid a stale process
        // object authorizing a different bundle after a process exits.
        guard let current = NSRunningApplication(processIdentifier: app.processIdentifier),
              isAllowed(current), !current.isTerminated else { continue }
        if kill(current.processIdentifier, SIGTERM) != 0 && errno != ESRCH {
            fputs("error: could not send handled SIGTERM to Aexus PID \(current.processIdentifier)\n", stderr)
            exit(1)
        }
    }
    if !remaining().isEmpty { awaitExit(seconds: 4) }
    let survivors = remaining()
    guard survivors.isEmpty else {
        fputs("error: Aexus declined graceful termination; cleanup was not performed (PIDs: \(survivors.map { String($0.processIdentifier) }.joined(separator: ", ")))\n", stderr)
        exit(1)
    }
    rejectUnlistedApplications()
    
    if removeAfterQuiescence {
        for path in orderedPaths {
            // Check again immediately before each individual deletion. A process
            // launched after discovery/quiescence causes failure, never a forced kill.
            let running = applicationsAtRisk(under: path)
            guard running.isEmpty else {
                fputs("error: a bundle is running at or below \(path); refusing removal\n", stderr)
                exit(1)
            }
            do {
                try FileManager.default.removeItem(atPath: path)
            } catch {
                let nsError = error as NSError
                if nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.Code.fileNoSuchFile.rawValue {
                    continue
                }
                fputs("error: could not remove \(path): \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
    }
}

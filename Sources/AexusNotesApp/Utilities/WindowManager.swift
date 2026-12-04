import Foundation
import SwiftUI
import AppKit
import Quartz
import UniformTypeIdentifiers
import AexusCore

/// Centralized macOS AppKit utilities for window level (Float-on-Top), Quick Look,
/// NSOpenPanel / NSSavePanel file dialogs, and native NSPrintOperation printing/PDF export.
@MainActor
public final class WindowManager: NSObject, ObservableObject {
    public static let shared = WindowManager()

    /// True whenever desktop window activation/focus theft must be suppressed
    /// (headless tests, offscreen visual audits, or `AEXUS_NO_ACTIVATE=1`).
    public static var isActivationSuppressed: Bool {
        let env = ProcessInfo.processInfo.environment
        if let noActivate = env["AEXUS_NO_ACTIVATE"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           noActivate == "1" || noActivate == "true" || noActivate == "yes" {
            return true
        }
        if let auditDir = env["AEXUS_AUDIT_DIR"], !auditDir.isEmpty { return true }
        if let fusionDir = env["AEXUS_FUSION_AUDIT_DIR"], !fusionDir.isEmpty { return true }
        if let commercialDir = env["AEXUS_COMMERCIAL_AUDIT_DIR"], !commercialDir.isEmpty { return true }
        if env["XCTestConfigurationFilePath"] != nil { return true }
        return false
    }

    @Published public private(set) var isKeyWindowFloating: Bool = false

    private let quickLookCoordinator = QuickLookPreviewCoordinator()
    private var windowObservers: [NSObjectProtocol] = []

    private override init() {
        super.init()
        let center = NotificationCenter.default
        let update: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                self?.refreshKeyWindowFloatingState()
            }
        }
        windowObservers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main, using: update))
        windowObservers.append(center.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main, using: update))
    }

    // MARK: - Float-on-Top

    public func refreshKeyWindowFloatingState() {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        isKeyWindowFloating = window?.level == .floating
    }

    /// Sets an `NSWindow`'s floating level (matching Apple Notes `Window -> Float on Top`).
    public func setWindowFloating(_ window: NSWindow?, floating: Bool) {
        guard let window else { return }
        window.level = floating ? .floating : .normal
        if floating {
            window.collectionBehavior.insert(.fullScreenAuxiliary)
        } else {
            window.collectionBehavior.remove(.fullScreenAuxiliary)
        }
        if window === NSApp.keyWindow || window === NSApp.mainWindow {
            isKeyWindowFloating = floating
        }
    }

    /// Toggles Float-on-Top on the current key window and returns the new floating state.
    @discardableResult
    public func toggleKeyWindowFloating() -> Bool {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return false }
        let nextFloating = window.level != .floating
        setWindowFloating(window, floating: nextFloating)
        return nextFloating
    }

    /// Brings the main Aexus-Note window forward if open.
    public func bringMainWindowToFront() {
        guard !Self.isActivationSuppressed else { return }
        NSApp.activate(ignoringOtherApps: true)
        if let mainWindow = NSApp.windows.first(where: { $0.title == "Aexus-Note" || $0.isMainWindow }) {
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            NSApp.windows.first?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - Quick Look

    /// Presents a native macOS `QLPreviewPanel` for `url`, falling back to `NSWorkspace.shared.open` if unavailable.
    public func previewFile(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            NSSound.beep()
            return
        }

        quickLookCoordinator.previewURLs = [url]

        guard let panel = QLPreviewPanel.shared() else {
            NSWorkspace.shared.open(url)
            return
        }

        panel.dataSource = quickLookCoordinator
        panel.delegate = quickLookCoordinator
        panel.currentPreviewItemIndex = 0
        panel.reloadData()

        if panel.isVisible {
            panel.orderFront(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }

        if !panel.isVisible {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - NSOpenPanel / NSSavePanel Helpers

    /// Lets the user choose one or more Markdown, Text, RTF, RTFD, or HTML files to import.
    public func chooseFilesToImport() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = L10n.t("导入笔记", "Import Notes")
        panel.message = L10n.t("选择要导入的 Markdown、纯文本、RTF、RTFD 或 HTML 文件。", "Select Markdown, Plain Text, RTF, RTFD, or HTML files to import.")
        panel.prompt = L10n.t("导入", "Import")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true

        var types: [UTType] = [.plainText, .rtf, .rtfd, .html]
        if let md = UTType(filenameExtension: "md") {
            types.insert(md, at: 0)
        }
        if let markdown = UTType(filenameExtension: "markdown") {
            types.insert(markdown, at: 1)
        }
        panel.allowedContentTypes = types

        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Lets the user choose a directory (for importing a folder, exporting Markdown, or saving a backup).
    public func chooseDirectory(title: String, message: String? = nil, prompt: String = L10n.t("选择", "Choose")) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Lets the user select an `.aexusbackup` bundle directory to restore.
    public func chooseBackupToRestore() -> URL? {
        let panel = NSOpenPanel()
        panel.title = L10n.t("恢复 Aexus-Note 备份", "Restore Aexus-Note Backup")
        panel.message = L10n.t("选择包含 manifest.json 的 .aexusbackup 备份文件夹。", "Select an .aexusbackup folder containing manifest.json.")
        panel.prompt = L10n.t("恢复", "Restore")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Lets the user pick arbitrary files to attach to the current note.
    public func chooseAttachmentFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = L10n.t("添加附件", "Attach Files")
        panel.prompt = L10n.t("添加", "Attach")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }

    /// Presents a native `NSSavePanel` for exporting a single file.
    public func chooseSaveLocation(
        title: String,
        defaultFilename: String,
        allowedContentTypes: [UTType]
    ) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = defaultFilename
        panel.allowedContentTypes = allowedContentTypes
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    // MARK: - Native Print / PDF via NSPrintOperation

    /// Opens the standard macOS Print sheet (`NSPrintOperation`), including native "Save as PDF…".
    public func printNote(_ note: Note, importExportService: ImportExportService) {
        let printInfo = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
        printInfo.topMargin = 48
        printInfo.bottomMargin = 48
        printInfo.leftMargin = 54
        printInfo.rightMargin = 54
        printInfo.isHorizontallyCentered = false
        printInfo.isVerticallyCentered = false
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic

        let printableWidth = max(360, printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin)
        let aquaAppearance = NSAppearance(named: .aqua)
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: printableWidth, height: 800))
        textView.appearance = aquaAppearance
        textView.backgroundColor = .white
        textView.drawsBackground = true
        textView.textColor = .black
        textView.isEditable = false

        let attributed = buildPrintableAttributedString(for: note, importExportService: importExportService, appearance: aquaAppearance)
        textView.textStorage?.setAttributedString(attributed)
        textView.sizeToFit()

        let operation = NSPrintOperation(view: textView, printInfo: printInfo)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.jobTitle = note.title.isEmpty ? L10n.t("无标题笔记", "Untitled Note") : note.title

        if let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow {
            operation.runModal(for: hostWindow, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    private func buildPrintableAttributedString(
        for note: Note,
        importExportService: ImportExportService,
        appearance: NSAppearance?
    ) -> NSAttributedString {
        var decoded: NSAttributedString?
        let decodeWork = {
            if let rtfData = try? importExportService.exportRTF(note),
               let attributed = try? NSAttributedString(
                   data: rtfData,
                   options: [.documentType: NSAttributedString.DocumentType.rtf],
                   documentAttributes: nil
               ) {
                decoded = attributed
            }
        }
        if let appearance {
            appearance.performAsCurrentDrawingAppearance(decodeWork)
        } else {
            decodeWork()
        }

        if let decoded {
            let mutable = NSMutableAttributedString(attributedString: decoded)
            let fullRange = NSRange(location: 0, length: mutable.length)
            let darkInk = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
            mutable.enumerateAttribute(.foregroundColor, in: fullRange, options: []) { value, range, _ in
                guard let color = value as? NSColor,
                      let rgb = color.usingColorSpace(.sRGB) else {
                    mutable.addAttribute(.foregroundColor, value: darkInk, range: range)
                    return
                }
                let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
                if luminance > 0.78 {
                    mutable.addAttribute(.foregroundColor, value: darkInk, range: range)
                }
            }
            return mutable
        }

        let fallback = importExportService.exportPlainText(note)
        return NSAttributedString(
            string: fallback,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
            ]
        )
    }
}

// MARK: - Quick Look Coordinator

private final class QuickLookPreviewCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    var previewURLs: [URL] = []

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURLs.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard previewURLs.indices.contains(index) else { return nil }
        return previewURLs[index] as NSURL
    }
}

// MARK: - SwiftUI Window Floating Modifier

/// Invisible AppKit bridge that updates the hosting `NSWindow`'s floating level only when changed.
private struct WindowFloatingBridge: NSViewRepresentable {
    let isFloating: Bool

    final class Coordinator {
        var lastApplied: Bool?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if isFloating {
                WindowManager.shared.setWindowFloating(view.window, floating: true)
            }
            context.coordinator.lastApplied = isFloating
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard context.coordinator.lastApplied != isFloating else { return }
        context.coordinator.lastApplied = isFloating
        DispatchQueue.main.async {
            WindowManager.shared.setWindowFloating(nsView.window, floating: isFloating)
        }
    }
}

extension View {
    /// Configures the enclosing macOS window to float above standard windows (`NSWindow.level = .floating`).
    public func windowFloating(_ isFloating: Bool) -> some View {
        background(WindowFloatingBridge(isFloating: isFloating))
    }
}

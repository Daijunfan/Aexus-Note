import Foundation
import SwiftUI
import AppKit
import Quartz
import UniformTypeIdentifiers
import AexusCore

/// Centralized macOS AppKit utilities for window level (Float-on-Top), Quick Look,
/// NSOpenPanel / NSSavePanel file dialogs, and native NSPrintOperation printing/PDF export.
@MainActor
public final class WindowManager: NSObject {
    public static let shared = WindowManager()

    private let quickLookCoordinator = QuickLookPreviewCoordinator()

    private override init() {
        super.init()
    }

    // MARK: - Float-on-Top

    /// Sets an `NSWindow`'s floating level (matching Apple Notes `Window -> Float on Top`).
    public func setWindowFloating(_ window: NSWindow?, floating: Bool) {
        guard let window else { return }
        window.level = floating ? .floating : .normal
        if floating {
            window.collectionBehavior.insert(.fullScreenAuxiliary)
        } else {
            window.collectionBehavior.remove(.fullScreenAuxiliary)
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

    /// Brings the main Aexus Notes window forward if open.
    public func bringMainWindowToFront() {
        NSApp.activate(ignoringOtherApps: true)
        if let mainWindow = NSApp.windows.first(where: { $0.title == "Aexus Notes" || $0.isMainWindow }) {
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
        panel.title = "Import Notes"
        panel.message = "Select Markdown, Plain Text, RTF, RTFD, or HTML files to import."
        panel.prompt = "Import"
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
    public func chooseDirectory(title: String, message: String? = nil, prompt: String = "Choose") -> URL? {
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
        panel.title = "Restore Aexus Notes Backup"
        panel.message = "Select an .aexusbackup folder containing manifest.json."
        panel.prompt = "Restore"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Lets the user pick arbitrary files to attach to the current note.
    public func chooseAttachmentFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = "Attach Files"
        panel.prompt = "Attach"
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
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: printableWidth, height: 800))
        textView.backgroundColor = .white
        textView.drawsBackground = true
        textView.isEditable = false

        let attributed = buildPrintableAttributedString(for: note, importExportService: importExportService)
        textView.textStorage?.setAttributedString(attributed)
        textView.sizeToFit()

        let operation = NSPrintOperation(view: textView, printInfo: printInfo)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        operation.jobTitle = note.title.isEmpty ? "Untitled Note" : note.title

        if let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow {
            operation.runModal(for: hostWindow, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    private func buildPrintableAttributedString(
        for note: Note,
        importExportService: ImportExportService
    ) -> NSAttributedString {
        if let rtfData = try? importExportService.exportRTF(note),
           let attributed = try? NSAttributedString(
               data: rtfData,
               options: [.documentType: NSAttributedString.DocumentType.rtf],
               documentAttributes: nil
           ) {
            return attributed
        }
        let fallback = importExportService.exportPlainText(note)
        return NSAttributedString(
            string: fallback,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13),
                .foregroundColor: NSColor.black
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

/// Invisible AppKit bridge that updates the hosting `NSWindow`'s floating level.
private struct WindowFloatingBridge: NSViewRepresentable {
    let isFloating: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            WindowManager.shared.setWindowFloating(view.window, floating: isFloating)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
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

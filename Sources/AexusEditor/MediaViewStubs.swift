import Foundation
import SwiftUI
import AexusCore

// Temporary Wave-2 compile-only stubs for `editor-media`'s 5 views.
// Deleted during Wave-3 merge when `feat/editor-media` joins `feat/editor-text`.

public struct TableEditorView: View {
    @Binding private var data: TableData
    private let isReadOnly: Bool
    private let onDeleteBlock: (() -> Void)?
    private let onConvertToText: ((String) -> Void)?

    public init(
        data: Binding<TableData>,
        isReadOnly: Bool = false,
        onDeleteBlock: (() -> Void)? = nil,
        onConvertToText: ((String) -> Void)? = nil
    ) {
        self._data = data
        self.isReadOnly = isReadOnly
        self.onDeleteBlock = onDeleteBlock
        self.onConvertToText = onConvertToText
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Table (\(data.rowCount)x\(data.columnCount))", systemImage: "tablecells")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !isReadOnly {
                    if let onConvertToText {
                        Button("Convert to Text") {
                            onConvertToText(data.plainText)
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                    if let onDeleteBlock {
                        Button(role: .destructive, action: onDeleteBlock) {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            Text(data.plainText.isEmpty ? "Empty Table" : data.plainText)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.secondary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
        )
    }
}

public struct SketchCanvasView: View {
    @Binding private var sketch: SketchPayload
    private let noteId: UUID
    private let attachmentStore: AttachmentStore
    private let isReadOnly: Bool
    private let onPreviewSaved: ((Attachment) -> Void)?
    private let onDeleteBlock: (() -> Void)?

    public init(
        sketch: Binding<SketchPayload>,
        noteId: UUID,
        attachmentStore: AttachmentStore,
        isReadOnly: Bool = false,
        onPreviewSaved: ((Attachment) -> Void)? = nil,
        onDeleteBlock: (() -> Void)? = nil
    ) {
        self._sketch = sketch
        self.noteId = noteId
        self.attachmentStore = attachmentStore
        self.isReadOnly = isReadOnly
        self.onPreviewSaved = onPreviewSaved
        self.onDeleteBlock = onDeleteBlock
    }

    public var body: some View {
        HStack {
            Label("Sketch (\(sketch.strokes.count) strokes)", systemImage: "scribble.variable")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if !isReadOnly, let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .frame(minHeight: max(120, sketch.canvasHeight * 0.5), alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.secondary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        )
    }
}

public struct AudioRecorderView: View {
    private let noteId: UUID
    @Binding private var attachmentId: UUID?
    @Binding private var duration: TimeInterval
    @Binding private var transcript: String?
    private let attachmentStore: AttachmentStore
    private let isReadOnly: Bool
    private let onRecordingSaved: ((Attachment) -> Void)?
    private let onDeleteBlock: (() -> Void)?

    public init(
        noteId: UUID,
        attachmentId: Binding<UUID?>,
        duration: Binding<TimeInterval>,
        transcript: Binding<String?>,
        attachmentStore: AttachmentStore,
        isReadOnly: Bool = false,
        onRecordingSaved: ((Attachment) -> Void)? = nil,
        onDeleteBlock: (() -> Void)? = nil
    ) {
        self.noteId = noteId
        self._attachmentId = attachmentId
        self._duration = duration
        self._transcript = transcript
        self.attachmentStore = attachmentStore
        self.isReadOnly = isReadOnly
        self.onRecordingSaved = onRecordingSaved
        self.onDeleteBlock = onDeleteBlock
    }

    public var body: some View {
        HStack {
            Label("Audio Recording (\(Int(duration.rounded()))s)", systemImage: "waveform")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if !isReadOnly, let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.secondary.opacity(0.08))
        )
    }
}

public struct AttachmentCardView: View {
    private let attachmentId: UUID
    private let noteId: UUID
    @Binding private var displaySize: AttachmentDisplaySize
    private let attachmentStore: AttachmentStore
    private let isReadOnly: Bool
    private let onQuickLook: ((URL) -> Void)?
    private let onDeleteBlock: (() -> Void)?

    public init(
        attachmentId: UUID,
        noteId: UUID,
        displaySize: Binding<AttachmentDisplaySize>,
        attachmentStore: AttachmentStore,
        isReadOnly: Bool = false,
        onQuickLook: ((URL) -> Void)? = nil,
        onDeleteBlock: (() -> Void)? = nil
    ) {
        self.attachmentId = attachmentId
        self.noteId = noteId
        self._displaySize = displaySize
        self.attachmentStore = attachmentStore
        self.isReadOnly = isReadOnly
        self.onQuickLook = onQuickLook
        self.onDeleteBlock = onDeleteBlock
    }

    public var body: some View {
        HStack {
            Label("Attachment \(attachmentId.uuidString.prefix(8))", systemImage: "paperclip")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if !isReadOnly, let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.secondary.opacity(0.08))
        )
    }
}

public struct WebBookmarkCardView: View {
    private let url: String
    private let title: String?
    private let descriptionText: String?
    private let isReadOnly: Bool
    private let onDeleteBlock: (() -> Void)?

    public init(
        url: String,
        title: String?,
        descriptionText: String?,
        isReadOnly: Bool = false,
        onDeleteBlock: (() -> Void)? = nil
    ) {
        self.url = url
        self.title = title
        self.descriptionText = descriptionText
        self.isReadOnly = isReadOnly
        self.onDeleteBlock = onDeleteBlock
    }

    public var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? url)
                    .font(.subheadline.weight(.semibold))
                if let descriptionText, !descriptionText.isEmpty {
                    Text(descriptionText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Text(url)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if !isReadOnly, let onDeleteBlock {
                Button(role: .destructive, action: onDeleteBlock) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.secondary.opacity(0.08))
        )
    }
}

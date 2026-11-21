import SwiftUI
import AexusCore
import AexusEditor

// MARK: - Temporary Wave-2 Compile Stubs for `ui-secondary`
// Deleted during Wave-3 merge when `feat/ui-secondary` provides the 7 real view files.

public struct NotesGalleryView: View {
    public let notes: [Note]
    @Binding public var selectedNoteId: UUID?
    @Binding public var selectedNoteIds: Set<UUID>
    public let foldersById: [UUID: Folder]
    public let attachmentStore: AttachmentStore
    public let groupByDate: Bool
    public let accentColor: Color
    public let onSelectNote: (UUID) -> Void
    public let onOpenInNewWindow: (UUID) -> Void
    public let onTogglePin: (UUID) -> Void
    public let onToggleLock: (UUID) -> Void
    public let onDuplicate: (UUID) -> Void
    public let onDelete: (UUID) -> Void
    public let onRestore: (UUID) -> Void

    public init(
        notes: [Note],
        selectedNoteId: Binding<UUID?>,
        selectedNoteIds: Binding<Set<UUID>>,
        foldersById: [UUID: Folder],
        attachmentStore: AttachmentStore,
        groupByDate: Bool,
        accentColor: Color,
        onSelectNote: @escaping (UUID) -> Void,
        onOpenInNewWindow: @escaping (UUID) -> Void,
        onTogglePin: @escaping (UUID) -> Void,
        onToggleLock: @escaping (UUID) -> Void,
        onDuplicate: @escaping (UUID) -> Void,
        onDelete: @escaping (UUID) -> Void,
        onRestore: @escaping (UUID) -> Void
    ) {
        self.notes = notes
        self._selectedNoteId = selectedNoteId
        self._selectedNoteIds = selectedNoteIds
        self.foldersById = foldersById
        self.attachmentStore = attachmentStore
        self.groupByDate = groupByDate
        self.accentColor = accentColor
        self.onSelectNote = onSelectNote
        self.onOpenInNewWindow = onOpenInNewWindow
        self.onTogglePin = onTogglePin
        self.onToggleLock = onToggleLock
        self.onDuplicate = onDuplicate
        self.onDelete = onDelete
        self.onRestore = onRestore
    }

    public var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(note.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text(note.isLocked ? "Locked" : note.snippet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
                    .padding(12)
                    .background(AppleNotesTheme.secondarySurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(selectedNoteId == note.id ? accentColor : Color.clear, lineWidth: 2)
                    )
                    .onTapGesture(count: 2) { onOpenInNewWindow(note.id) }
                    .onTapGesture {
                        selectedNoteId = note.id
                        selectedNoteIds = [note.id]
                        onSelectNote(note.id)
                    }
                }
            }
            .padding()
        }
    }
}

public struct SmartFolderEditorSheet: View {
    public let existingFolder: SmartFolder?
    public let allFolders: [Folder]
    public let availableTags: [String]
    public let onSave: (SmartFolder) -> Void
    public let onCancel: () -> Void

    @State private var name: String

    public init(
        existingFolder: SmartFolder?,
        allFolders: [Folder],
        availableTags: [String],
        onSave: @escaping (SmartFolder) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.existingFolder = existingFolder
        self.allFolders = allFolders
        self.availableTags = availableTags
        self.onSave = onSave
        self.onCancel = onCancel
        self._name = State(initialValue: existingFolder?.name ?? "New Smart Folder")
    }

    public var body: some View {
        VStack(spacing: 16) {
            Text(existingFolder == nil ? "New Smart Folder" : "Edit Smart Folder")
                .font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel", action: onCancel)
                Spacer()
                Button("Save") {
                    var folder = existingFolder ?? SmartFolder(name: name, rules: [.isPinned(true)])
                    folder.name = name
                    onSave(folder)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(width: 380)
    }
}

public struct LockedNoteGateView: View {
    public let noteTitle: String
    public let passwordHint: String?
    public let biometricsEnabled: Bool
    public let accentColor: Color
    public let onUnlockWithPassword: (String) -> Bool
    public let onUnlockWithBiometrics: () async -> Bool

    @State private var password = ""
    @State private var failed = false

    public init(
        noteTitle: String,
        passwordHint: String?,
        biometricsEnabled: Bool,
        accentColor: Color,
        onUnlockWithPassword: @escaping (String) -> Bool,
        onUnlockWithBiometrics: @escaping () async -> Bool
    ) {
        self.noteTitle = noteTitle
        self.passwordHint = passwordHint
        self.biometricsEnabled = biometricsEnabled
        self.accentColor = accentColor
        self.onUnlockWithPassword = onUnlockWithPassword
        self.onUnlockWithBiometrics = onUnlockWithBiometrics
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 34))
                .foregroundStyle(accentColor)
            Text("This note is locked")
                .font(.title3.bold())
            Text(noteTitle)
                .foregroundStyle(.secondary)
            if let passwordHint, !passwordHint.isEmpty {
                Text("Hint: \(passwordHint)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            SecureField("Enter Password", text: $password)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .onSubmit {
                    failed = !onUnlockWithPassword(password)
                }
            if failed {
                Text("Incorrect password")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Button("Unlock") {
                    failed = !onUnlockWithPassword(password)
                }
                .buttonStyle(.borderedProminent)
                if biometricsEnabled {
                    Button("Touch ID") {
                        Task { _ = await onUnlockWithBiometrics() }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public struct SetMasterPasswordSheet: View {
    public let onSave: (_ password: String, _ hint: String?) throws -> Void
    public let onCancel: () -> Void

    @State private var password = ""
    @State private var hint = ""
    @State private var errorMessage: String?

    public init(
        onSave: @escaping (_ password: String, _ hint: String?) throws -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(spacing: 12) {
            Text("Set Master Password").font(.headline)
            SecureField("Password", text: $password).textFieldStyle(.roundedBorder)
            TextField("Hint (optional)", text: $hint).textFieldStyle(.roundedBorder)
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Cancel", action: onCancel)
                Spacer()
                Button("Set Password") {
                    do {
                        try onSave(password, hint.isEmpty ? nil : hint)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(width: 340)
    }
}

public struct ChangeMasterPasswordSheet: View {
    public let onChange: (_ oldPassword: String, _ newPassword: String, _ hint: String?) throws -> Void
    public let onCancel: () -> Void

    @State private var oldPassword = ""
    @State private var newPassword = ""
    @State private var hint = ""
    @State private var errorMessage: String?

    public init(
        onChange: @escaping (_ oldPassword: String, _ newPassword: String, _ hint: String?) throws -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onChange = onChange
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(spacing: 12) {
            Text("Change Master Password").font(.headline)
            SecureField("Current Password", text: $oldPassword).textFieldStyle(.roundedBorder)
            SecureField("New Password", text: $newPassword).textFieldStyle(.roundedBorder)
            TextField("Hint (optional)", text: $hint).textFieldStyle(.roundedBorder)
            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Cancel", action: onCancel)
                Spacer()
                Button("Change Password") {
                    do {
                        try onChange(oldPassword, newPassword, hint.isEmpty ? nil : hint)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(width: 360)
    }
}

public struct AttachmentBrowserView: View {
    public let attachments: [Attachment]
    public let notesById: [UUID: Note]
    public let attachmentStore: AttachmentStore
    public let accentColor: Color
    public let onJumpToNote: (UUID) -> Void
    public let onQuickLook: (URL) -> Void
    public let onDeleteAttachment: (Attachment) -> Void

    public init(
        attachments: [Attachment],
        notesById: [UUID: Note],
        attachmentStore: AttachmentStore,
        accentColor: Color,
        onJumpToNote: @escaping (UUID) -> Void,
        onQuickLook: @escaping (URL) -> Void,
        onDeleteAttachment: @escaping (Attachment) -> Void
    ) {
        self.attachments = attachments
        self.notesById = notesById
        self.attachmentStore = attachmentStore
        self.accentColor = accentColor
        self.onJumpToNote = onJumpToNote
        self.onQuickLook = onQuickLook
        self.onDeleteAttachment = onDeleteAttachment
    }

    public var body: some View {
        List(attachments) { attachment in
            HStack {
                Text(attachment.filename)
                Spacer()
                Button("Quick Look") {
                    onQuickLook(attachmentStore.fileURL(for: attachment))
                }
                Button("Show in Note") {
                    onJumpToNote(attachment.noteId)
                }
                Button("Delete", role: .destructive) {
                    onDeleteAttachment(attachment)
                }
            }
        }
    }
}

public struct QuickNoteWindowView: View {
    @Binding public var note: Note?
    public let settings: AppSettings
    @ObservedObject public var commandController: EditorCommandController
    public let attachmentStore: AttachmentStore
    public let availableNotes: [NoteSummary]
    public let availableTags: [String]
    public let onDocumentChange: (NoteDocument) -> Void
    public let onCreateNewQuickNote: () -> Void
    public let onOpenInMainWindow: (UUID) -> Void
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onAttachmentAdded: (Attachment) -> Void

    public init(
        note: Binding<Note?>,
        settings: AppSettings,
        commandController: EditorCommandController,
        attachmentStore: AttachmentStore,
        availableNotes: [NoteSummary],
        availableTags: [String],
        onDocumentChange: @escaping (NoteDocument) -> Void,
        onCreateNewQuickNote: @escaping () -> Void,
        onOpenInMainWindow: @escaping (UUID) -> Void,
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onAttachmentAdded: @escaping (Attachment) -> Void
    ) {
        self._note = note
        self.settings = settings
        self.commandController = commandController
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.onDocumentChange = onDocumentChange
        self.onCreateNewQuickNote = onCreateNewQuickNote
        self.onOpenInMainWindow = onOpenInMainWindow
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onAttachmentAdded = onAttachmentAdded
    }

    public var body: some View {
        VStack {
            HStack {
                Text("Quick Note").font(.headline)
                Spacer()
                Button("New", action: onCreateNewQuickNote)
                if let current = note {
                    Button("Open in Main") { onOpenInMainWindow(current.id) }
                }
            }
            .padding(10)
            if let current = note {
                NoteEditorView(
                    document: Binding(
                        get: { current.document },
                        set: { newDoc in
                            note?.document = newDoc
                            onDocumentChange(newDoc)
                        }
                    ),
                    noteId: current.id,
                    settings: settings,
                    commandController: commandController,
                    attachmentStore: attachmentStore,
                    availableNotes: availableNotes,
                    availableTags: availableTags,
                    onOpenNoteLink: onOpenNoteLink,
                    onCreateNoteLink: onCreateNoteLink,
                    onSelectTag: { _ in },
                    onAttachmentAdded: onAttachmentAdded
                )
            }
        }
    }
}

public struct DetachedNoteWindowView: View {
    @Binding public var note: Note?
    public let settings: AppSettings
    public let attachmentStore: AttachmentStore
    public let availableNotes: [NoteSummary]
    public let availableTags: [String]
    public let onDocumentChange: (NoteDocument) -> Void
    public let onOpenNoteLink: (UUID) -> Void
    public let onCreateNoteLink: (String) -> UUID?
    public let onAttachmentAdded: (Attachment) -> Void

    @StateObject private var commandController = EditorCommandController()

    public init(
        note: Binding<Note?>,
        settings: AppSettings,
        attachmentStore: AttachmentStore,
        availableNotes: [NoteSummary],
        availableTags: [String],
        onDocumentChange: @escaping (NoteDocument) -> Void,
        onOpenNoteLink: @escaping (UUID) -> Void,
        onCreateNoteLink: @escaping (String) -> UUID?,
        onAttachmentAdded: @escaping (Attachment) -> Void
    ) {
        self._note = note
        self.settings = settings
        self.attachmentStore = attachmentStore
        self.availableNotes = availableNotes
        self.availableTags = availableTags
        self.onDocumentChange = onDocumentChange
        self.onOpenNoteLink = onOpenNoteLink
        self.onCreateNoteLink = onCreateNoteLink
        self.onAttachmentAdded = onAttachmentAdded
    }

    public var body: some View {
        Group {
            if let current = note {
                NoteEditorView(
                    document: Binding(
                        get: { current.document },
                        set: { newDoc in
                            note?.document = newDoc
                            onDocumentChange(newDoc)
                        }
                    ),
                    noteId: current.id,
                    settings: settings,
                    commandController: commandController,
                    attachmentStore: attachmentStore,
                    availableNotes: availableNotes,
                    availableTags: availableTags,
                    onOpenNoteLink: onOpenNoteLink,
                    onCreateNoteLink: onCreateNoteLink,
                    onSelectTag: { _ in },
                    onAttachmentAdded: onAttachmentAdded
                )
            } else {
                Text("Note not found")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

public struct TemplatePickerSheet: View {
    public let templates: [NoteTemplate]
    public let onSelectTemplate: (NoteTemplate) -> Void
    public let onCreateCustomTemplate: (String, String, String) -> Void
    public let onCancel: () -> Void

    public init(
        templates: [NoteTemplate],
        onSelectTemplate: @escaping (NoteTemplate) -> Void,
        onCreateCustomTemplate: @escaping (String, String, String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.templates = templates
        self.onSelectTemplate = onSelectTemplate
        self.onCreateCustomTemplate = onCreateCustomTemplate
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(spacing: 12) {
            Text("Choose a Template").font(.headline)
            List(templates) { template in
                Button(template.name) {
                    onSelectTemplate(template)
                }
            }
            HStack {
                Button("Cancel", action: onCancel)
                Spacer()
                Button("Save Current as Template") {
                    onCreateCustomTemplate("Custom Template", "doc.text", "Saved from current note")
                }
            }
        }
        .padding()
        .frame(width: 420, height: 340)
    }
}

public struct SettingsView: View {
    @Binding public var settings: AppSettings
    public let hasMasterPassword: Bool
    public let onOpenSetPassword: () -> Void
    public let onOpenChangePassword: () -> Void
    public let onImportFiles: () -> Void
    public let onImportFolder: () -> Void
    public let onExportAllMarkdown: () -> Void
    public let onCreateBackup: () -> Void
    public let onRestoreBackup: () -> Void

    public init(
        settings: Binding<AppSettings>,
        hasMasterPassword: Bool,
        onOpenSetPassword: @escaping () -> Void,
        onOpenChangePassword: @escaping () -> Void,
        onImportFiles: @escaping () -> Void,
        onImportFolder: @escaping () -> Void,
        onExportAllMarkdown: @escaping () -> Void,
        onCreateBackup: @escaping () -> Void,
        onRestoreBackup: @escaping () -> Void
    ) {
        self._settings = settings
        self.hasMasterPassword = hasMasterPassword
        self.onOpenSetPassword = onOpenSetPassword
        self.onOpenChangePassword = onOpenChangePassword
        self.onImportFiles = onImportFiles
        self.onImportFolder = onImportFolder
        self.onExportAllMarkdown = onExportAllMarkdown
        self.onCreateBackup = onCreateBackup
        self.onRestoreBackup = onRestoreBackup
    }

    public var body: some View {
        Form {
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(AppAppearance.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            Button(hasMasterPassword ? "Change Master Password…" : "Set Master Password…") {
                if hasMasterPassword { onOpenChangePassword() } else { onOpenSetPassword() }
            }
            HStack {
                Button("Import Files…", action: onImportFiles)
                Button("Import Folder…", action: onImportFolder)
                Button("Export Markdown…", action: onExportAllMarkdown)
            }
            HStack {
                Button("Create Backup…", action: onCreateBackup)
                Button("Restore Backup…", action: onRestoreBackup)
            }
        }
        .padding()
        .frame(width: 460, height: 280)
    }
}

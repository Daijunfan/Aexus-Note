import Foundation
import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers
import AexusCore
import AexusEditor
import AexusGraph
import AexusWorkspace
import AexusStudy

// MARK: - Navigation & Workspace Enums

public enum SidebarDestination: Hashable, Identifiable {
    case allNotes
    case quickNotes
    case locked
    case folder(UUID)
    case smartFolder(UUID)
    case taskCategory(UUID)
    case recentlyDeleted

    public var id: String {
        switch self {
        case .allNotes: return "allNotes"
        case .quickNotes: return "quickNotes"
        case .locked: return "locked"
        case .folder(let id): return "folder:\(id.uuidString)"
        case .smartFolder(let id): return "smartFolder:\(id.uuidString)"
        case .taskCategory(let id): return "taskCategory:\(id.uuidString)"
        case .recentlyDeleted: return "recentlyDeleted"
        }
    }
}

public enum SidebarActivityTab: String, CaseIterable, Identifiable {
    case explorer
    case study
    case workspace
    case mindmap
    case tagsAndSmart
    case attachments
    case graph
    case drawio
    case trash

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .explorer: return L10n.t("笔记与页面", "Notes & Pages")
        case .study: return L10n.t("超级阅读器", "Super Reader")
        case .workspace: return L10n.t("页面与数据库", "Pages & Databases")
        case .mindmap: return L10n.t("思维导图", "Mind Map")
        case .tagsAndSmart: return L10n.t("标签与智能文件夹", "Tags & Smart Folders")
        case .attachments: return L10n.t("附件中心", "Attachments")
        case .graph: return L10n.t("笔记拓扑", "Note Topology")
        case .drawio: return L10n.t("节点流图", "Node Flow")
        case .trash: return L10n.t("最近删除", "Recently Deleted")
        }
    }

    public var systemImage: String {
        switch self {
        case .explorer: return "folder"
        case .study: return "book.pages"
        case .workspace: return "square.grid.2x2"
        case .mindmap: return "arrow.triangle.branch"
        case .tagsAndSmart: return "tag"
        case .attachments: return "paperclip"
        case .graph: return "point.3.connected.trianglepath.dotted"
        case .drawio: return "flowchart"
        case .trash: return "trash"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .explorer: return "⌃1"
        case .study: return "⌘6"
        case .workspace: return "⌘7"
        case .mindmap: return "⌘8"
        case .tagsAndSmart: return "⌃3"
        case .attachments: return "⌃4"
        case .graph: return "⌘4"
        case .drawio: return "⌘5"
        case .trash: return "⌃6"
        }
    }
}

public enum ExplorerScope: String, CaseIterable, Identifiable {
    case tree
    case all
    case quick
    case locked

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tree: return L10n.t("目录树", "Tree")
        case .all: return L10n.t("全部", "All")
        case .quick: return L10n.t("快速", "Quick")
        case .locked: return L10n.t("已锁定", "Locked")
        }
    }
}

public enum WorkspaceViewMode: String, CaseIterable, Identifiable {
    case list
    case gallery
    case attachments
    case graph

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .list: return L10n.t("列表", "List")
        case .gallery: return L10n.t("画廊", "Gallery")
        case .attachments: return L10n.t("附件", "Attachments")
        case .graph: return L10n.t("笔记拓扑", "Note Topology")
        }
    }

    public var systemImage: String {
        switch self {
        case .list: return "list.bullet"
        case .gallery: return "square.grid.2x2"
        case .attachments: return "paperclip"
        case .graph: return "point.3.connected.trianglepath.dotted"
        }
    }
}

public enum NoteExportFormat: String, CaseIterable, Identifiable {
    case markdown
    case html
    case pdf
    case rtf
    case plainText

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .markdown: return "Markdown (.md)"
        case .html: return "HTML (.html)"
        case .pdf: return "PDF (.pdf)"
        case .rtf: return L10n.t("富文本 (.rtf)", "Rich Text (.rtf)")
        case .plainText: return L10n.t("纯文本 (.txt)", "Plain Text (.txt)")
        }
    }

    public var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .html: return "html"
        case .pdf: return "pdf"
        case .rtf: return "rtf"
        case .plainText: return "txt"
        }
    }

    public var utType: UTType {
        switch self {
        case .markdown: return UTType(filenameExtension: "md") ?? .plainText
        case .html: return .html
        case .pdf: return .pdf
        case .rtf: return .rtf
        case .plainText: return .plainText
        }
    }
}

public struct ToastItem: Identifiable, Equatable {
    public let id = UUID()
    public let message: String
    public let icon: String
    public let isError: Bool

    public init(message: String, icon: String = "checkmark.circle.fill", isError: Bool = false) {
        self.message = message
        self.icon = icon
        self.isError = isError
    }
}

public struct PasswordPromptRequest: Identifiable {
    public enum Action {
        case lockNote(UUID)
        case removeLock(UUID)
    }

    public let id = UUID()
    public let action: Action
    public let title: String
    public let subtitle: String
}


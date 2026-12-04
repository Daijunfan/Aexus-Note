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

@MainActor
extension AppState {
    // MARK: - Encryption, Locking & Touch ID

    public func toggleLock(noteId: UUID) {
        guard let target = noteSummary(for: noteId) else { return }
        if target.isLocked {
            requestRemoveLock(noteId: noteId)
        } else {
            requestLockNote(noteId: noteId)
        }
    }

    public func requestLockNote(noteId: UUID) {
        guard flushPendingSavesReportingOutcome().isDrained else { return }
        guard hasMasterPassword else {
            pendingLockAfterPasswordSetupNoteId = noteId
            isSetMasterPasswordPresented = true
            return
        }
        if let password = sessionMasterPassword {
            performLockNote(noteId: noteId, password: password)
        } else {
            passwordPromptRequest = PasswordPromptRequest(
                action: .lockNote(noteId),
                title: L10n.t("锁定笔记", "Lock Note"),
                subtitle: L10n.t("输入主密码以使用 AES-256 加密此笔记。", "Enter your master password to encrypt this note with AES-256.")
            )
        }
    }

    public func requestRemoveLock(noteId: UUID) {
        guard flushPendingSavesReportingOutcome().isDrained else { return }
        if let password = sessionMasterPassword {
            performRemoveLock(noteId: noteId, password: password)
        } else {
            passwordPromptRequest = PasswordPromptRequest(
                action: .removeLock(noteId),
                title: L10n.t("移除锁定", "Remove Lock"),
                subtitle: L10n.t("输入主密码以永久移除此笔记的加密保护。", "Enter your master password to permanently remove encryption from this note.")
            )
        }
    }

    public func submitPasswordPrompt(password: String) -> Bool {
        guard let request = passwordPromptRequest else { return false }
        guard cryptoService.verifyMasterPassword(password) else {
            return false
        }
        sessionMasterPassword = password
        if settings.useBiometricsForLockedNotes {
            cryptoService.storeKeychainSecret(password)
        }
        passwordPromptRequest = nil
        switch request.action {
        case .lockNote(let noteId):
            performLockNote(noteId: noteId, password: password)
        case .removeLock(let noteId):
            performRemoveLock(noteId: noteId, password: password)
        }
        return true
    }

    private func performLockNote(noteId: UUID, password: String) {
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation(for: noteId)
                _ = try requireRepository().lockNote(id: noteId, password: password)
                unlockedNoteCache.removeValue(forKey: noteId)
                reloadAll()
                drawioStore.redactLockedNotesEverywhere([noteId])
                showToast(L10n.t("笔记已锁定", "Note locked"), icon: "lock.fill")
            }
        } catch {
            showToast(L10n.t("锁定失败：\(error.localizedDescription)", "Lock failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    private func performRemoveLock(noteId: UUID, password: String) {
        do {
            try withNativeWriteBarrier {
                markNoteCatalogMutation(for: noteId)
                _ = try requireRepository().removeLock(id: noteId, password: password)
                unlockedNoteCache.removeValue(forKey: noteId)
                reloadAll()
                if drawioStore.isBootstrapped {
                    drawioStore.pushAllNoteMetadataOverlays()
                }
                showToast(L10n.t("已移除笔记锁定", "Removed lock from note"), icon: "lock.open.fill")
            }
        } catch {
            showToast(L10n.t("移除锁定失败：\(error.localizedDescription)", "Remove lock failed: \(error.localizedDescription)"), icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func unlockNote(id: UUID, password: String) -> Bool {
        do {
            let repo = try requireRepository()
            let decrypted = try repo.unlockNote(id: id, password: password)
            unlockedNoteCache[id] = decrypted
            sessionMasterPassword = password
            recordUserActivity()
            if settings.useBiometricsForLockedNotes {
                cryptoService.storeKeychainSecret(password)
            }
            rebuildNotesByIdCache()
            if let document = pendingDocumentSaves.latestDocument(for: id) {
                liveDraftDocuments[id] = document
                commitDocumentSave(noteId: id)
                if pendingDocumentSaves.currentIdentity(for: id) != nil {
                    processDebouncedDraftMetrics(for: id)
                }
            }
            navigationHistory.prune(keeping: Set(noteSummariesById.keys))
            syncNavigationHistoryFlags()
            rebuildSidebarSnapshot()
            syncEditorStatsFromActiveNote()
            refreshActiveNoteContext()
            if drawioStore.isBootstrapped {
                drawioStore.pushAllNoteMetadataOverlays()
            }
            showToast(L10n.t("已解锁笔记", "Unlocked note"), icon: "lock.open.fill")
            return true
        } catch {
            return false
        }
    }

    public func unlockNoteWithBiometrics(id: UUID) async -> Bool {
        guard settings.useBiometricsForLockedNotes else { return false }
        let authenticated = await cryptoService.authenticateWithBiometrics(
            reason: L10n.t("解锁 Aexus-Note 中的加密笔记", "Unlock your encrypted note in Aexus-Note")
        )
        guard authenticated else { return false }
        guard let storedPassword = sessionMasterPassword ?? cryptoService.loadKeychainSecret() else {
            showToast(L10n.t("请先输入一次密码以启用触控 ID 解锁", "Enter password once to enable Touch ID unlock"), icon: "touchid", isError: true)
            return false
        }
        return unlockNote(id: id, password: storedPassword)
    }

    public func lockAllNotes(showToast shouldShowToast: Bool = true, reason: String? = nil) {
        do {
            try withNativeWriteBarrier {
                let lockedIds = Set(unlockedNoteCache.keys)
                let hadUnlocked = !unlockedNoteCache.isEmpty || sessionMasterPassword != nil
                for id in lockedIds {
                    if retireDurableNativeNoteOverlay(noteId: id) {
                        noteBodyCache.removeValue(for: id)
                    }
                }
                try pendingDocumentSaves.requireDrained()
                unlockedNoteCache.removeAll()
                sessionMasterPassword = nil
                reloadAll()
                let allCurrentlyLockedIds = Set((activeNoteSummaries + recentlyDeletedNoteSummaries).filter(\.isLocked).map(\.id)).union(lockedIds)
                if !allCurrentlyLockedIds.isEmpty {
                    drawioStore.redactLockedNotesEverywhere(Array(allCurrentlyLockedIds))
                } else if drawioStore.isBootstrapped {
                    drawioStore.pushAllNoteMetadataOverlays()
                }
                if shouldShowToast && hadUnlocked {
                    showToast(reason ?? L10n.t("已锁定全部加密笔记", "Locked all protected notes"), icon: "lock.fill")
                }
            }
        } catch {
            showToast(error.localizedDescription, icon: "exclamationmark.triangle.fill", isError: true)
        }
    }

    public func setMasterPassword(_ password: String, hint: String?) throws {
        try withNativeWriteBarrier {
            try cryptoService.setMasterPassword(password, hint: hint)
            hasMasterPassword = true
            sessionMasterPassword = password
            if settings.useBiometricsForLockedNotes {
                cryptoService.storeKeychainSecret(password)
            }
            isSetMasterPasswordPresented = false
            showToast(L10n.t("已设置主密码", "Master password configured"), icon: "lock.shield.fill")

            if let pendingNoteId = pendingLockAfterPasswordSetupNoteId {
                pendingLockAfterPasswordSetupNoteId = nil
                performLockNote(noteId: pendingNoteId, password: password)
            }
        }
    }

    public func changeMasterPassword(old: String, new: String, hint: String?) throws {
        try withNativeWriteBarrier {
            markNoteCatalogMutation()
            try requireRepository().changeMasterPasswordAndReencryptLockedNotes(old: old, new: new, hint: hint)
            sessionMasterPassword = new
            if settings.useBiometricsForLockedNotes {
                cryptoService.storeKeychainSecret(new)
            }
            isChangeMasterPasswordPresented = false
            reloadAll()
            showToast(L10n.t("主密码已更新并重新加密所有锁定笔记", "Master password updated & locked notes re-encrypted"), icon: "lock.shield.fill")
        }
    }

}

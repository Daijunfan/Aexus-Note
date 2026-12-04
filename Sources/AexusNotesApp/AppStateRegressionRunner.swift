#if DEBUG
import AppKit
import Combine
import Foundation
import SQLite3
import Darwin
import AexusCore
import AexusEditor

/// Manager-only opt-in runner; invoke before normal scenes.
/// Requires the approved native public flush/pending bridge and outer-barrier capture.
/// No synthetic receipts or direct draft-buffer mutations are used.
@MainActor
enum AppStateRegressionRunner {
    /// Opt-in deterministic native-input injection before catalog admission; absent from Release.
    static var beforeNoteCatalogAdmission: ((AppState) -> Void)?

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
    private struct Scenario {
        let name: String
        let body: @MainActor (Fixture) throws -> Void
    }

    static func run(outputDirectory: String) {
        do { try execute(outputDirectory: outputDirectory) }
        catch {
            fputs("AppState regression failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func execute(outputDirectory: String) throws {
        try expect(outputDirectory.hasPrefix("/"), "Report directory must be absolute.")
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        try expect(NSApplication.shared.activationPolicy() == .prohibited, "Activation was not suppressed.")
        try expect(!NSApplication.shared.windows.contains(where: \.isVisible), "A window was already visible.")
        let output = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixtures = output.appendingPathComponent("fixtures-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fixtures, withIntermediateDirectories: true)
        let priorArguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        var arguments = priorArguments
        arguments["aexus.appLanguage"] = "en"
        UserDefaults.standard.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(priorArguments, forName: UserDefaults.argumentDomain) }

        let scenarios: [Scenario] = [
            .init(name: "primary_autosave_failure_edit_retry", body: primaryFailureRetry),
            .init(name: "real_aba_delayed_receipt", body: delayedABAReceipt),
            .init(name: "committed_content_repair_without_body_rewrite", body: incomingRepair),
            .init(name: "checked_barrier_blocks_lifecycle_and_preserves_epoch", body: failedLifecycleBarrier),
            .init(name: "metadata_and_deletion_actions_preserve_write_intent", body: metadataAndDeletion),
            .init(name: "initial_and_external_metadata_identical_body_freshness", body: bodyFreshness),
            .init(name: "async_smart_folder_publication_from_real_edit", body: smartFolderPublication),
            .init(name: "attached_native_pending_catalog_admission", body: attachedNativeCatalogAdmission),
            .init(name: "attached_native_pending_capture_before_checked_flush", body: attachedNativePending)
        ]
        var records: [[String: Any]] = []
        for scenario in scenarios {
            let directory = fixtures.appendingPathComponent(scenario.name, isDirectory: true)
            let fixture = try Fixture(directory: directory)
            let started = DispatchTime.now().uptimeNanoseconds
            do {
                try scenario.body(fixture)
                try expect(!NSApplication.shared.windows.contains(where: \.isVisible), "Scenario displayed a window.")
                records.append(["name": scenario.name, "passed": true, "elapsed_ms": elapsed(started),
                                "database": fixture.databaseURL.path, "evidence": fixture.evidence])
            } catch {
                records.append(["name": scenario.name, "passed": false, "elapsed_ms": elapsed(started),
                                "database": fixture.databaseURL.path, "evidence": fixture.evidence,
                                "error": String(describing: error)])
                try writeReport(records, expected: scenarios.count, output: output)
                throw error
            }
            try writeReport(records, expected: scenarios.count, output: output)
        }
    }

    private static func primaryFailureRetry(_ f: Fixture) throws {
        let original = try f.seed("Primary original\nDurable original content.")
        let state = try f.start()
        state.navigateToNote(id: original.id)
        try prepareBody(state, id: original.id)
        try f.installFaults()
        try f.control(original.id, rejectContent: true)
        let firstDraft = NoteDocument.fromPlainText("Primary B\nA pending edit must survive a failed write.")
        state.updateNoteDocument(noteId: original.id, document: firstDraft)
        let firstTicket = try ticket(state, original.id)
        try waitUntil("actual autosave primary failure") {
            state.toastItem?.isError == true
                && state.toastItem?.message.contains("V2REG_PRIMARY_BODY_FAILURE") == true
                && !state.nativeNoteFlushOutcome().acceptedWorkRemaining
        }
        try expect(try f.note(original.id).document == original.document, "Failed autosave changed durable content.")
        try expect(try f.bodyUpdates() == 0, "A rolled-back write was counted as committed.")
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == firstTicket, "Failed autosave lost its ticket.")
        try expect(state.documentBinding(for: original.id).wrappedValue == firstDraft, "Failed autosave lost visible intent.")

        let latest = NoteDocument.fromPlainText("Primary C\nLatest edited content must win on explicit retry.")
        state.updateNoteDocument(noteId: original.id, document: latest)
        let latestTicket = try ticket(state, original.id)
        try expect(latestTicket != firstTicket && latestTicket.storeEpoch == firstTicket.storeEpoch,
                   "Retry edit did not issue a distinct ticket in the same lifetime.")
        try f.control(original.id)
        let outcome = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        f.evidence["retry_outcome"] = describe(outcome)
        try expect(outcome.isDrained, "Retry did not drain content and follow-up obligations.")
        try expect(try f.note(original.id).document == latest, "Retry did not persist the latest edit.")
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == nil, "Latest successful ticket stayed pending.")
        try expect(state.documentBinding(for: original.id).wrappedValue == latest, "Receipt replaced current editor content.")
        let committedCount = try f.bodyUpdates()
        let again = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        let repeatedCount = try f.bodyUpdates()
        try expect(again.isDrained && repeatedCount == committedCount, "A drained flush rewrote the body.")
        f.evidence["failed_ticket"] = describe(firstTicket)
        f.evidence["latest_ticket"] = describe(latestTicket)
        f.evidence["committed_body_updates"] = committedCount
        f.evidence["durable_final_text"] = text(try f.note(original.id).document)
    }

    private static func delayedABAReceipt(_ f: Fixture) throws {
        let original = try f.seed("ABA base\nOriginal durable text.")
        let state = try f.start()
        state.navigateToNote(id: original.id)
        try prepareBody(state, id: original.id)
        try f.installFaults()
        try f.control(original.id, tripAfterFirst: true)
        let a = NoteDocument.fromPlainText("ABA A\nReuse this exact document value for both A edits.")
        let b = NoteDocument.fromPlainText("ABA B\nThe intervening document is different.")
        let gate = try SQLiteWriterGate(databaseURL: f.databaseURL)
        defer { gate.close() }
        state.updateNoteDocument(noteId: original.id, document: a)
        let first = try ticket(state, original.id)
        try waitUntil("real autosave admission behind SQLite writer gate") {
            state.nativeNoteFlushOutcome().acceptedWorkRemaining
        }
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == first, "First A was not the admitted current draft.")
        try gate.release()

        // Keep MainActor occupied. The real SQLite worker commits, but its queued
        // MainActor completion cannot execute before the following B/final-A edits.
        try pollWithoutRunLoop("first A committed, receipt undelivered") {
            try f.bodyUpdates(for: original.id) == 1
        }
        try expect(try f.note(original.id).document == a, "First A did not actually commit.")
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == first, "Receipt ran before the controlled checkpoint.")
        state.updateNoteDocument(noteId: original.id, document: b)
        let middle = try ticket(state, original.id)
        state.updateNoteDocument(noteId: original.id, document: a)
        let latest = try ticket(state, original.id)
        try expect(first.sequence < middle.sequence && middle.sequence < latest.sequence
                   && first.storeEpoch == latest.storeEpoch, "A/B/A tickets did not advance.")

        // First commit armed a real SQL rejection for the latest write.
        let failed = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        f.evidence["intermediate_outcome"] = describe(failed)
        let sawOldReceipt = failed.outcomes.contains {
            if case .committed(let receipt, _) = $0 { return receipt.ticket == first }
            return false
        }
        let sawLatestFailure = failed.outcomes.contains {
            if case .unconfirmed(let candidate, let failure) = $0 {
                return candidate == latest && failure.stage == .primaryTransaction
            }
            return false
        }
        try expect(sawOldReceipt, "Drain did not return the actual delayed first-A receipt.")
        try expect(sawLatestFailure, "Latest A did not encounter the armed SQL failure.")
        try expect(!failed.isDrained && state.pendingNativeNoteSaveRevisions[original.id] == latest,
                   "Old equal-content receipt cleared the latest A intent.")
        try expect(state.documentBinding(for: original.id).wrappedValue == a, "ABA receipt changed visible final A.")
        try expect(try f.bodyUpdates(for: original.id) == 1, "Unexpected second committed body write.")
        try f.control(original.id)
        let retried = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        try expect(retried.isDrained, "Final A retry did not drain.")
        try expect(try f.note(original.id).document == a, "Final A retry changed its content.")
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == nil, "Final A ticket remained pending.")
        f.evidence["first_ticket"] = describe(first)
        f.evidence["middle_ticket"] = describe(middle)
        f.evidence["latest_ticket"] = describe(latest)
        f.evidence["retry_outcome"] = describe(retried)
        f.evidence["committed_body_updates"] = try f.bodyUpdates()
        f.evidence["receipt_control"] = "Real SQLite gate; committed-row polling without MainActor pumping."
    }

    private static func incomingRepair(_ f: Fixture) throws {
        let target = try f.seed("Repair Old Target\nOriginal target body.")
        let source = try f.seed("Repair Referrer\n[[Repair Old Target]] and [[Repair New Target]]")
        let state = try f.start()
        state.navigateToNote(id: target.id)
        try prepareBody(state, id: target.id)
        try f.installFaults()
        try expect(try f.linkCount(source: source.id, target: target.id, title: target.title) > 0,
                   "Fixture lacks its initial resolved incoming link.")
        try f.control(source.id, rejectLinks: true)
        let edited = NoteDocument.fromPlainText("Repair New Target\nContent commits before incoming publication.")
        state.updateNoteDocument(noteId: target.id, document: edited)
        let editedTicket = try ticket(state, target.id)
        let failed = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        f.evidence["content_committed_repair_failed"] = describe(failed)
        let sawRepairFailure = failed.outcomes.contains {
            if case .committed(let receipt, .failed(let failure)) = $0 {
                return receipt.ticket == editedTicket && failure.stage == .incomingLinkPublication
            }
            return false
        }
        try expect(sawRepairFailure, "Fault did not occur in post-COMMIT incoming-link publication.")
        try expect(try f.note(target.id).document == edited, "Post-COMMIT failure lost durable content.")
        try expect(state.pendingNativeNoteSaveRevisions[target.id] == nil, "Durable content was not acknowledged.")
        try expect(!failed.isDrained && failed.incomingLinkRepairPending, "Repair-only failure passed the barrier.")
        try expect(failed.pendingRevisions.isEmpty, "Repair-only scenario retains an unexpected content ticket.")
        let durable = try f.note(target.id)
        let sourceBefore = try f.note(source.id)
        let beforeCount = try f.bodyUpdates()
        try expect(beforeCount == 1, "Target body did not commit exactly once.")
        var entered = false
        var rejected = false
        do {
            try state.withNativeWriteBarrier { entered = true }
        } catch let error as NativeWriteBarrierError {
            rejected = true
            try expect(error.outcome.incomingLinkRepairPending, "Barrier lost the repair obligation.")
        }
        try expect(rejected && !entered, "Repair-only failure allowed lifecycle mutation.")
        try expect(try f.bodyUpdates() == beforeCount, "Failed repair/barrier rewrote a body.")
        try f.control(source.id)
        let repaired = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        f.evidence["repair_outcome"] = describe(repaired)
        try expect(repaired.isDrained && !repaired.incomingLinkRepairPending, "Explicit repair did not finish.")
        let after = try f.note(target.id)
        try expect(after.document == durable.document && after.updatedAt == durable.updatedAt,
                   "Repair changed target content or timestamp.")
        try expect(try f.note(source.id).document == sourceBefore.document, "Repair rewrote referring content.")
        try expect(try f.bodyUpdates() == beforeCount, "Repair performed a body UPDATE, including an equal-byte rewrite.")
        try expect(try f.linkCount(source: source.id, target: target.id, title: after.title) > 0,
                   "Repair did not publish the current incoming relation.")
        let again = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        let againCount = try f.bodyUpdates()
        try expect(again.isDrained && againCount == beforeCount, "Settled repair was not a no-op.")
        f.evidence["body_updates_before_and_after_repair"] = beforeCount
        f.evidence["durable_text"] = text(after.document)
    }

    private static func failedLifecycleBarrier(_ f: Fixture) throws {
        let original = try f.seed("Barrier original\nOriginal durable content.")
        let state = try f.start()
        state.navigateToNote(id: original.id)
        try prepareBody(state, id: original.id)
        let oldPassword = "Aexus-regression-old-credential"
        let newPassword = "Aexus-regression-new-credential"
        try state.setMasterPassword(oldPassword, hint: nil)
        try f.installFaults()
        try f.control(original.id, rejectContent: true)
        let draft = NoteDocument.fromPlainText("Barrier pending\nLatest intent must not be discarded.")
        state.updateNoteDocument(noteId: original.id, document: draft)
        let before = try ticket(state, original.id)
        let failed = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        try expect(!failed.isDrained && failed.pendingRevisions[original.id] == before,
                   "Injected primary failure did not remain pending.")
        var entered = false
        var rejected = false
        do {
            try state.withNativeWriteBarrier { entered = true }
        } catch is NativeWriteBarrierError {
            rejected = true
        }
        try expect(rejected && !entered, "Failed barrier executed its mutation closure.")
        state.requestLockNote(noteId: original.id)
        try expect(!(try f.note(original.id).isLocked), "Lock transitioned despite failed persistence.")
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == before, "Failed lock dropped/reissued its ticket.")
        var credentialRejected = false
        do {
            try state.changeMasterPassword(old: oldPassword, new: newPassword, hint: nil)
        } catch is NativeWriteBarrierError {
            credentialRejected = true
        }
        try expect(credentialRejected, "Credential action did not report the failed barrier.")
        try expect(state.cryptoService.verifyMasterPassword(oldPassword)
                   && !state.cryptoService.verifyMasterPassword(newPassword), "Credential changed across failed barrier.")
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == before, "Failed transition changed ticket/epoch.")
        try expect(state.documentBinding(for: original.id).wrappedValue == draft, "Failed transition lost visible intent.")
        try expect(try f.note(original.id).document == original.document, "Failed transition changed durable body.")

        try f.control(original.id)
        let recovered = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        try expect(recovered.isDrained, "Barrier recovery failed.")
        try state.changeMasterPassword(old: oldPassword, new: newPassword, hint: nil)
        try expect(state.cryptoService.verifyMasterPassword(newPassword), "Retried credential transition failed.")
        state.requestLockNote(noteId: original.id)
        try expect(try f.note(original.id).isLocked, "Retried lock failed.")
        try expect(state.unlockNote(id: original.id, password: newPassword), "Fixture note could not unlock.")
        try expect(state.documentBinding(for: original.id).wrappedValue == draft, "Lock/unlock lost latest content.")
        f.evidence["retained_ticket_and_epoch"] = describe(before)
        f.evidence["failed_outcome"] = describe(failed)
        f.evidence["recovered_outcome"] = describe(recovered)
    }

    private static func metadataAndDeletion(_ f: Fixture) throws {
        let destination = try f.repository.createFolder(name: "Regression destination")
        let original = try f.seed("Metadata original\nA note with a pending content change.")
        let sibling = try f.repository.createNote(inFolder: destination.id,
                                                  document: .fromPlainText("Metadata sibling\nOrdering reference."))
        let state = try f.start()
        state.navigateToNote(id: original.id)
        try prepareBody(state, id: original.id)
        try f.installFaults()
        let draft = NoteDocument.fromPlainText("Metadata latest\nContent survives folder, pin and ordering actions.")
        state.updateNoteDocument(noteId: original.id, document: draft)
        state.moveNote(noteId: original.id, toFolder: destination.id)
        state.togglePin(noteId: original.id)
        state.reorderNotes(inFolder: destination.id, orderedNoteIds: [sibling.id, original.id])
        let drained = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        let saved = try f.note(original.id)
        let savedSibling = try f.note(sibling.id)
        try expect(drained.isDrained && saved.document == draft, "Metadata actions lost current content.")
        try expect(saved.folderId == destination.id && saved.isPinned, "Receipt restored stale folder/pin metadata.")
        try expect(saved.sortOrder > savedSibling.sortOrder, "Receipt restored stale manual ordering.")

        try f.control(original.id, rejectContent: true)
        let deletionDraft = NoteDocument.fromPlainText("Deletion pending\nSoft delete must respect its checked barrier.")
        state.updateNoteDocument(noteId: original.id, document: deletionDraft)
        let pending = try ticket(state, original.id)
        state.deleteNote(noteId: original.id)
        try expect(!(try f.note(original.id).isDeleted), "Soft delete crossed a failed required barrier.")
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == pending, "Failed soft delete dropped its draft.")
        try f.control(original.id)
        state.deleteNote(noteId: original.id)
        try expect(try f.note(original.id).isDeleted, "Soft delete did not succeed after retry.")
        try expect(try f.note(original.id).document == deletionDraft, "Successful soft delete lost newest body.")
        state.restoreNote(noteId: original.id)
        try expect(!(try f.note(original.id).isDeleted), "Restore action failed.")
        state.deleteNote(noteId: original.id)
        state.deleteNote(noteId: original.id)
        try expect(try f.repository.fetchNote(id: original.id) == nil, "Permanent delete left a durable row.")
        let afterDelete = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        try expect(afterDelete.isDrained && state.pendingNativeNoteSaveRevisions[original.id] == nil,
                   "Deleted lifetime retained a write obligation.")
        try expect(try f.repository.fetchNote(id: original.id) == nil, "Late save resurrected a deleted row.")
        f.evidence["metadata_outcome"] = describe(drained)
        f.evidence["deleted_ticket"] = describe(pending)
        f.evidence["post_delete_outcome"] = describe(afterDelete)
    }

    private static func bodyFreshness(_ f: Fixture) throws {
        let tail = String(repeating: "stable padding ", count: 80)
        let quick = try f.seed("Fresh quick\n" + tail + "alpha", isQuick: true)
        let detached = try f.seed("Fresh detached\n" + tail + "alpha")
        let main = try f.seed("Fresh main\n" + tail + "alpha", isPinned: true)
        let state = try f.start()
        try expect(state.selectedNoteId == main.id, "Pinned fixture did not select the expected main note.")
        try prepareBody(state, id: main.id)
        try expect(state.documentBinding(for: main.id).wrappedValue == main.document,
                   "Prepared initial main binding read an empty/stale body.")
        state.ensureQuickNoteReady()
        try expect(state.quickNoteId == quick.id, "Existing Quick Note was replaced.")
        let noteCount = try f.countNotes()
        state.pinNoteBody(quick.id)
        state.pinNoteBody(detached.id)
        defer {
            state.unpinNoteBody(quick.id)
            state.unpinNoteBody(detached.id)
        }
        // Same asynchronous preparation method used by PreparedNoteBodyHost.
        try prepareBody(state, id: quick.id)
        try prepareBody(state, id: detached.id)
        try expect(state.quickNoteBinding.wrappedValue?.document == quick.document, "Prepared Quick binding lacks real content.")
        try expect(state.detachedNoteBinding(for: detached.id).wrappedValue?.document == detached.document,
                   "Prepared detached binding lacks real content.")
        try expect(try f.countNotes() == noteCount, "Quick preparation created a duplicate note.")

        var refreshed: [UUID: NoteDocument] = [:]
        for initial in [main, quick, detached] {
            var external = try f.note(initial.id)
            let beforeSummary = AexusCore.NoteSummary(external)
            external.document = .fromPlainText(text(external.document).replacingOccurrences(of: "alpha", with: "omega"))
            let committed = try f.repository.saveNote(external, preserveUpdatedAt: true, duringEditing: true)
            try expect(AexusCore.NoteSummary(committed) == beforeSummary, "Freshness fixture changed a summary field.")
            try expect(committed.document != initial.document, "Freshness fixture did not change the body.")
            refreshed[initial.id] = committed.document
        }
        state.reloadAll()
        for id in [main.id, quick.id, detached.id] {
            try prepareBody(state, id: id)
            guard let expected = refreshed[id] else { throw Failure("Missing expected fixture body.") }
            try expect(state.documentBinding(for: id).wrappedValue == expected,
                       "Pinned body stayed stale after metadata-identical preserveUpdatedAt reload: \(id).")
        }
        try expect(state.quickNoteBinding.wrappedValue?.document == refreshed[quick.id], "Quick model stayed stale.")
        try expect(state.detachedNoteBinding(for: detached.id).wrappedValue?.document == refreshed[detached.id],
                   "Detached model stayed stale.")

        let local = NoteDocument.fromPlainText("Fresh main\nNewer local intent must survive an external reload.")
        state.updateNoteDocument(noteId: main.id, document: local)
        let pending = try ticket(state, main.id)
        var external = try f.note(main.id)
        external.document = .fromPlainText(text(external.document).replacingOccurrences(of: "omega", with: "delta"))
        _ = try f.repository.saveNote(external, preserveUpdatedAt: true, duringEditing: true)
        state.reloadAll()
        try expect(state.documentBinding(for: main.id).wrappedValue == local, "External reload replaced newer local draft.")
        try expect(state.pendingNativeNoteSaveRevisions[main.id] == pending, "External reload dropped/reissued intent.")
        let outcome = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        let persisted = try f.note(main.id)
        try expect(outcome.isDrained && persisted.document == local, "Retained local edit did not persist.")
        f.evidence["metadata_identical_external_bodies"] = 3
        f.evidence["local_ticket_preserved"] = describe(pending)
        f.evidence["final_outcome"] = describe(outcome)
        f.evidence["presentation_scope"] = "Real async preparation/pin APIs and bindings; root host transition visuals are a separate Manager gate."
    }

    private static func smartFolderPublication(_ f: Fixture) throws {
        let needle = "zz_smart_folder_tail_marker_41"
        let padding = String(repeating: "unchanged prefix words ", count: 80)
        let target = try f.seed("Smart folder target\n" + padding + needle, isPinned: true)
        let reference = try f.seed("Smart folder reference\n" + padding + needle)
        _ = try f.seed("Smart folder nonmatch\n" + padding + "neutral ending")
        let folder = SmartFolder(
            name: "Regression tail plaintext", matchMode: .all,
            rules: [.textContains(needle)]
        )
        try f.repository.saveSmartFolder(folder)
        try expect(target.plainText.contains(needle)
                   && !target.title.contains(needle) && !target.snippet.contains(needle),
                   "The smart-folder fixture must require plaintext beyond the snippet.")

        let state = try f.start()
        try expect(state.sidebarStore.snapshot.smartFolderRows.first(where: { $0.id == folder.id })?.matchCount == 2,
                   "Initial visible smart-folder count is not immediately correct.")
        state.navigateToNote(id: target.id)
        state.pinNoteBody(target.id)
        defer { state.unpinNoteBody(target.id) }
        try prepareBody(state, id: target.id)
        state.sidebarStore.selectedDestination = .smartFolder(folder.id)

        @MainActor func visibleMatches(_ count: Int, _ ids: Set<UUID>) -> Bool {
            let snapshot = state.sidebarStore.snapshot
            return snapshot.smartFolderRows.first(where: { $0.id == folder.id })?.matchCount == count
                && Set(snapshot.displayedNotes.map(\.id)) == ids
                && snapshot.displayedNotes.count == ids.count
        }
        try waitUntil("initial smart-folder list membership") {
            visibleMatches(2, [target.id, reference.id])
        }
        try f.installFaults()
        let gate = try SQLiteWriterGate(databaseURL: f.databaseURL)
        defer { gate.close() }
        let edited = NoteDocument.fromPlainText("Smart folder target\n" + padding + "neutral ending")
        state.updateNoteDocument(noteId: target.id, document: edited)
        let pending = try ticket(state, target.id)
        // The writer is held, so this must be the real 80 ms draft projection.
        // This 1.5 s deadline stays below DatabaseManager's 5 s writer busy timeout.
        try waitUntil("deferred smart-folder draft publication before COMMIT", timeout: 1.5) {
            state.pendingNativeNoteSaveRevisions[target.id] == pending
                && state.noteCatalogStore.draftMetadata(for: target.id) != nil
                && visibleMatches(1, [reference.id])
        }
        try expect(try f.note(target.id).document == target.document, "Draft assertion ran after a body COMMIT.")
        try expect(try f.bodyUpdates() == 0, "A body committed while the independent writer gate was held.")
        let stillDurable = try f.note(target.id)
        try expect(state.noteCatalogStore.summary(for: target.id) == AexusCore.NoteSummary(stillDurable),
                   "Uncommitted draft changed the catalog's persisted metadata.")
        try expect(state.documentBinding(for: target.id).wrappedValue == edited, "Visible draft was lost.")
        try gate.release()

        // Do not force a flush/reload or invoke projection helpers: exercise the actual
        // 300 ms autosave, receipt consumption, and asynchronous persisted projection.
        try waitUntil("real autosave acknowledgment") {
            state.pendingNativeNoteSaveRevisions[target.id] == nil
        }
        let durable = try f.note(target.id)
        try expect(durable.document == edited, "Autosave receipt did not correspond to durable edited content.")
        try expect(!durable.title.contains(needle) && !durable.snippet.contains(needle)
                   && !durable.plainText.contains(needle), "Committed fixture still contains the removed tail marker.")
        let committedSummary = AexusCore.NoteSummary(durable)
        try waitUntil("post-COMMIT catalog and smart-folder publication") {
            state.noteCatalogStore.summary(for: target.id) == committedSummary
                && state.noteCatalogStore.draftMetadata(for: target.id) == nil
                && visibleMatches(1, [reference.id])
        }
        try expect(try f.bodyUpdates() == 1, "One ordinary edit did not produce exactly one durable body update.")
        f.evidence["smart_folder_id"] = folder.id.uuidString
        f.evidence["draft_ticket"] = describe(pending)
        f.evidence["visible_counts_initial_draft_committed"] = [2, 1, 1]
        f.evidence["final_visible_note_ids"] = state.sidebarStore.snapshot.displayedNotes.map { $0.id.uuidString }
        f.evidence["persisted_catalog_matches_durable_summary"] = true
        f.evidence["draft_projection_retired"] = true
        f.evidence["scope"] = "Real updateNoteDocument, deferred draft publication, natural autosave, receipt and async catalog; no native keyboard event."
    }

    /// Real native pending text injected at the authorized DEBUG admission boundary.
    /// The binding is the production Main editor binding, not a fabricated draft receipt.
    private static func attachedNativeCatalogAdmission(_ f: Fixture) throws {
        let needle = "native_catalog_pending_needle_43"
        let padding = String(repeating: "original body words ", count: 80)
        let original = try f.seed("Native catalog admission\n" + padding + "final body")
        let folder = SmartFolder(
            name: "Native admission plaintext", matchMode: .all,
            rules: [.textContains(needle)]
        )
        try f.repository.saveSmartFolder(folder)
        let state = try f.start()
        state.navigateToNote(id: original.id)
        state.pinNoteBody(original.id)
        defer { state.unpinNoteBody(original.id) }
        try prepareBody(state, id: original.id)
        try waitUntil("initial catalog request settled") { state.noteCatalogProjectionTask == nil }
        try expect(state.sidebarStore.snapshot.smartFolderRows.first(where: { $0.id == folder.id })?.matchCount == 0,
                   "Initial native-admission smart-folder count is not zero.")
        guard let originalReference = state.noteBodyReference(for: original.id),
              let firstSegment = original.document.segments.first,
              case .richText(let segmentID, let paragraphs) = firstSegment else {
            throw Failure("Native-admission fixture lacks its real reference or rich-text segment.")
        }
        try expect(state.cachedBaseNoteBody(for: original.id)?.document == original.document,
                   "Pinned original body is not available.")
        try f.installFaults()

        let viewport = NSRect(x: 0, y: 0, width: 640, height: 420)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 640, height: 420),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: viewport)
        window.contentView = host
        let editor = AppleNotesTextView.makeTextKit1TextView(frame: viewport)
        let delegate = NativeDelegate()
        host.addSubview(editor)
        editor.noteId = original.id
        editor.segmentId = segmentID
        editor.attachmentStore = state.attachmentStore
        editor.isEditable = true
        editor.isSelectable = true
        editor.loadParagraphs(paragraphs, settings: state.settings, resetSelection: true)
        editor.delegate = delegate
        defer {
            beforeNoteCatalogAdmission = nil
            editor.onParagraphsChange = nil
            editor.delegate = nil
            editor.flushPendingDocumentChange()
            window.contentView = nil
            window.close()
        }
        try expect(editor.window === window && NSApplication.shared.windows.contains(where: { $0 === window }),
                   "Native-admission editor is not in the actual NSApp window tree.")
        try expect(!window.isVisible && !editor.hasMarkedText(), "Native-admission fixture is visible or composing.")
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        let beforeText = editor.string
        let suffix = " " + needle
        let expectedText = beforeText + suffix
        let responderBefore = window.firstResponder
        let keyBefore = NSApplication.shared.keyWindow
        let mainBefore = NSApplication.shared.mainWindow
        var hookInvocations = 0
        var hookCompleted = false
        var hookFailure: String?
        var callbackFailure: String?
        var observedNativePending = false
        var emissions = 0
        var bodyAndSegmentAvailableAtEmission = false
        var oldMetadataAtEmission = false
        var capturedTicket: EditorWriteTicket?

        editor.onParagraphsChange = { [weak state] updated in
            emissions += 1
            guard let state else {
                callbackFailure = "AppState disappeared during native admission."
                return
            }
            guard hookInvocations == 1, hookCompleted else {
                callbackFailure = "Native callback was not downstream of the completed admission hook."
                return
            }
            bodyAndSegmentAvailableAtEmission = state.cachedBaseNoteBody(for: original.id)?
                .document.segments.contains(where: { $0.id == segmentID }) == true
            oldMetadataAtEmission = state.noteCatalogStore.summary(for: original.id)?.isPinned == false
            let binding = state.documentBinding(for: original.id)
            var document = binding.wrappedValue
            guard bodyAndSegmentAvailableAtEmission,
                  let index = document.segments.firstIndex(where: { $0.id == segmentID }) else {
                callbackFailure = "Catalog invalidated the old body/segment before its native callback."
                return
            }
            guard oldMetadataAtEmission else {
                callbackFailure = "Changed catalog metadata published before native capture."
                return
            }
            document.segments[index] = .richText(id: segmentID, paragraphs: updated)
            binding.wrappedValue = document
            capturedTicket = state.pendingNativeNoteSaveRevisions[original.id]
        }

        // Change genuine persisted metadata through the independent repository.
        // AppState still owns the previous complete frame until the actual async refresh.
        let external = try f.repository.togglePin(id: original.id)
        try expect(external.isPinned && external.document == original.document,
                   "External metadata setup changed the body or failed to pin the note.")
        let freshCatalog = try f.repository.fetchNoteCatalogSnapshot(plans: [:])
        try expect(freshCatalog.referencesByID[original.id] == originalReference,
                   "Metadata setup changed the raw reference; this case targets unchanged-reference admission.")
        try expect(state.noteCatalogStore.summary(for: original.id)?.isPinned == false,
                   "AppState metadata changed before the requested background refresh.")
        let priorBodyUpdates = try f.bodyUpdates(for: original.id)

        // The old candidate contains pin=true but plaintext matchCount=0.
        // A valid post-capture frame must incorporate the real draft and have matchCount=1.
        // Observe the next snapshot value: @Published delivers before snapshot is assigned.
        var framesWithExternalMetadata = 0
        var staleCandidatePublished = false
        let subscription = state.sidebarStore.$snapshot.dropFirst().sink { next in
            guard hookInvocations > 0,
                  state.noteCatalogStore.summary(for: original.id)?.isPinned == true else { return }
            framesWithExternalMetadata += 1
            let count = next.smartFolderRows.first(where: { $0.id == folder.id })?.matchCount
            if count != 1 { staleCandidatePublished = true }
        }
        defer { subscription.cancel() }
        try expect(beforeNoteCatalogAdmission == nil, "Another native-admission audit hook is installed.")
        beforeNoteCatalogAdmission = { candidate in
            guard candidate === state else { return }
            beforeNoteCatalogAdmission = nil
            hookInvocations += 1
            guard state.pendingNativeNoteSaveRevisions[original.id] == nil,
                  state.cachedBaseNoteBody(for: original.id)?.document == original.document,
                  state.noteCatalogStore.summary(for: original.id)?.isPinned == false else {
                hookFailure = "Admission hook did not begin with the old genuine body and no staged draft."
                hookCompleted = true
                return
            }
            editor.insertText(suffix, replacementRange: editor.selectedRange())
            observedNativePending = editor.hasPendingDocumentChange
                && emissions == 0
                && state.pendingNativeNoteSaveRevisions[original.id] == nil
            if !observedNativePending || delegate.textChangeCount != 1 || editor.string != expectedText {
                hookFailure = "Real insert did not enter the attached native pending stage before admission."
            }
            hookCompleted = true
            // Return immediately into production native capture and FULL frame revalidation.
            // No manual flush, run-loop pumping, fake acknowledgement or buffer mutation.
        }
        state.requestNoteCatalogReload()
        try waitUntil("real native capture during catalog admission") {
            hookInvocations == 1 && (emissions > 0 || hookFailure != nil)
        }
        try expect(hookFailure == nil, hookFailure ?? "Admission hook failed.")
        try expect(callbackFailure == nil, callbackFailure ?? "Native callback failed.")
        try expect(hookInvocations == 1 && observedNativePending && emissions == 1,
                   "Admission did not capture the one actual native pending edit.")
        try expect(bodyAndSegmentAvailableAtEmission && oldMetadataAtEmission,
                   "Old binding ownership did not survive until capture.")
        guard let capturedTicket else { throw Failure("Native callback did not stage an actual write ticket.") }
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == capturedTicket,
                   "The stale catalog result cleared or replaced the captured draft ticket.")
        try expect(!editor.hasPendingDocumentChange
                   && text(state.documentBinding(for: original.id).wrappedValue) == expectedText,
                   "Captured native text was not retained by the actual document binding.")
        try expect(!staleCandidatePublished, "The pre-capture catalog result published an obsolete smart-folder count.")

        // Natural preparation, autosave, actual receipt, and asynchronous complete-frame publication.
        try waitUntil("native admission durable content", timeout: 6) {
            state.pendingNativeNoteSaveRevisions[original.id] == nil
                && !state.nativeNoteFlushOutcome().acceptedWorkRemaining
        }
        let durable = try f.note(original.id)
        try expect(text(durable.document) == expectedText && durable.isPinned,
                   "Autosave lost captured native text or newer independent pin metadata.")
        try waitUntil("native admission consistent final catalog", timeout: 6) {
            state.noteCatalogStore.summary(for: original.id) == AexusCore.NoteSummary(durable)
                && state.noteCatalogStore.draftMetadata(for: original.id) == nil
                && state.sidebarStore.snapshot.smartFolderRows.first(where: { $0.id == folder.id })?.matchCount == 1
        }
        try expect(framesWithExternalMetadata > 0 && !staleCandidatePublished,
                   "Full-frame revalidation failed: changed metadata accompanied an obsolete count.")
        try expect(state.noteBodyReference(for: original.id) == originalReference,
                   "Unchanged raw note identity drifted during admission.")
        try expect(try f.bodyUpdates(for: original.id) == priorBodyUpdates + 1,
                   "Captured native input did not commit exactly one body update.")
        try expect(emissions == 1 && window.firstResponder === responderBefore
                   && NSApplication.shared.keyWindow === keyBefore && NSApplication.shared.mainWindow === mainBefore,
                   "Admission altered focus or emitted the native edit more than once.")
        f.evidence["native_admission_hook_invocations"] = hookInvocations
        f.evidence["native_pending_observed_before_capture"] = observedNativePending
        f.evidence["original_body_and_segment_available_at_emission"] = bodyAndSegmentAvailableAtEmission
        f.evidence["old_metadata_at_emission"] = oldMetadataAtEmission
        f.evidence["captured_ticket"] = describe(capturedTicket)
        f.evidence["frames_with_external_metadata"] = framesWithExternalMetadata
        f.evidence["stale_candidate_published"] = staleCandidatePublished
        f.evidence["visible_counts_before_after"] = [0, 1]
        f.evidence["external_pin_preserved"] = durable.isPinned
        f.evidence["scope"] = "Real attached native insert and production binding/capture/catalog/autosave; DEBUG hook only orders insertion. No physical IME or full SwiftUI disposal claim."
    }

    private static func attachedNativePending(_ f: Fixture) throws {
        let original = try f.seed("Native pending\nFinal character initially lives only in TextKit.")
        let state = try f.start()
        state.navigateToNote(id: original.id)
        try prepareBody(state, id: original.id)
        try f.installFaults()
        guard let firstSegment = original.document.segments.first,
              case .richText(let segmentID, let paragraphs) = firstSegment else {
            throw Failure("Native fixture must start with a rich-text segment.")
        }
        let viewport = NSRect(x: 0, y: 0, width: 640, height: 420)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 640, height: 420),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: viewport)
        window.contentView = host
        let editor = AppleNotesTextView.makeTextKit1TextView(frame: viewport)
        let delegate = NativeDelegate()
        host.addSubview(editor)
        editor.noteId = original.id
        editor.segmentId = segmentID
        editor.attachmentStore = state.attachmentStore
        editor.isEditable = true
        editor.isSelectable = true
        editor.loadParagraphs(paragraphs, settings: state.settings, resetSelection: true)
        editor.delegate = delegate
        var emissions = 0
        editor.onParagraphsChange = { [weak state] updated in
            emissions += 1
            var document = original.document
            document.segments[0] = .richText(id: segmentID, paragraphs: updated)
            state?.updateNoteDocument(noteId: original.id, document: document)
        }
        defer {
            editor.onParagraphsChange = nil
            editor.delegate = nil
            editor.flushPendingDocumentChange()
            window.contentView = nil
            window.close()
        }
        try expect(editor.window === window && NSApplication.shared.windows.contains(where: { $0 === window }),
                   "Editor is not attached to the real NSApp window tree.")
        try expect(!window.isVisible, "Native fixture window became visible.")
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        let responderBefore = window.firstResponder
        let keyBefore = NSApplication.shared.keyWindow
        let mainBefore = NSApplication.shared.mainWindow
        let beforeText = editor.string
        let began = DispatchTime.now().uptimeNanoseconds
        editor.insertText("x", replacementRange: editor.selectedRange())
        let selectionAfterInsert = editor.selectedRange()
        try expect(delegate.textChangeCount == 1 && editor.string == beforeText + "x", "Actual native insertion did not run.")
        try expect(editor.hasPendingDocumentChange && emissions == 0, "Edit did not enter the native 45 ms pending stage.")
        try expect(state.pendingNativeNoteSaveRevisions[original.id] == nil, "Native callback had already reached AppState.")

        // Verify production outer-barrier capture; do not call NativeEditorFlush manually.
        let outcome = state.flushPendingSavesReportingOutcome(flushDrawioCanvas: false)
        f.evidence["outcome"] = describe(outcome)
        try expect(outcome.isDrained, "Checked flush did not drain captured native edit.")
        try expect(!editor.hasPendingDocumentChange && emissions == 1, "Barrier did not capture pending callback exactly once.")
        try expect(text(try f.note(original.id).document) == beforeText + "x", "Final native character was not durable.")
        try expect(editor.selectedRange() == selectionAfterInsert && window.firstResponder === responderBefore,
                   "Capture changed native selection/responder.")
        try expect(NSApplication.shared.keyWindow === keyBefore && NSApplication.shared.mainWindow === mainBefore
                   && !window.isVisible, "Capture activated or changed window focus.")
        try expect(try f.bodyUpdates() == 1, "Native capture did not produce one durable content write.")
        f.evidence["native_text_change_callbacks"] = delegate.textChangeCount
        f.evidence["native_document_emissions"] = emissions
        f.evidence["native_pending_before_checked_flush"] = true
        f.evidence["capture_and_drain_ms"] = elapsed(began)
        f.evidence["window_visible"] = window.isVisible
        f.evidence["input_scope"] = "Programmatic AppKit insertText with production delegate hooks; not a physical keyboard/IME event."
    }

    @MainActor
    private final class Fixture {
        let databaseURL: URL
        let attachmentURL: URL
        let database: DatabaseManager
        let repository: NoteRepository
        let folder: Folder
        var application: AppState?
        var evidence: [String: Any] = [:]

        init(directory: URL) throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            databaseURL = directory.appendingPathComponent("fixture.sqlite")
            attachmentURL = directory.appendingPathComponent("attachments", isDirectory: true)
            try FileManager.default.createDirectory(at: attachmentURL, withIntermediateDirectories: true)
            database = try DatabaseManager(databaseURL: databaseURL)
            repository = NoteRepository(database: database, attachmentStore: AttachmentStore(baseURL: attachmentURL))
            folder = try repository.defaultNotesFolder()
            var settings = try repository.loadSettings()
            settings.useBiometricsForLockedNotes = false
            try repository.saveSettings(settings)
        }

        func seed(_ value: String, isPinned: Bool = false, isQuick: Bool = false) throws -> Note {
            try repository.createNote(inFolder: folder.id, document: .fromPlainText(value),
                                      isPinned: isPinned, isQuickNote: isQuick)
        }

        func start() throws -> AppState {
            try AppStateRegressionRunner.expect(application == nil, "Fixture application started twice.")
            let state = AppState(databaseURL: databaseURL, attachmentsBaseURL: attachmentURL)
            try AppStateRegressionRunner.expect(state.startupError == nil && state.database != nil && state.repository != nil,
                       "AppState failed to open isolated fixture: \(state.startupError ?? "").")
            state.sidebarStore.isOnboardingPresented = false
            try AppStateRegressionRunner.expect(!state.settings.useBiometricsForLockedNotes,
                       "Fixture settings were not loaded from the prepared database.")
            application = state
            return state
        }

        func note(_ id: UUID) throws -> Note {
            guard let note = try repository.fetchNote(id: id) else { throw Failure("Expected durable note \(id).") }
            return note
        }

        func countNotes() throws -> Int {
            try database.read { try $0.query("SELECT COUNT(*) FROM notes;") { $0.int(0) }.first ?? 0 }
        }

        func bodyUpdates(for id: UUID? = nil) throws -> Int {
            try database.read { connection in
                if let id {
                    return try connection.query("SELECT COUNT(*) FROM v2_reg_body_audit WHERE note_id = ?;",
                                                params: [.uuid(id)]) { $0.int(0) }.first ?? 0
                }
                return try connection.query("SELECT COUNT(*) FROM v2_reg_body_audit;") { $0.int(0) }.first ?? 0
            }
        }

        func linkCount(source: UUID, target: UUID, title: String) throws -> Int {
            try database.read {
                try $0.query("SELECT COUNT(*) FROM note_links WHERE source_note_id = ? AND target_note_id = ? AND target_title = ?;",
                             params: [.uuid(source), .uuid(target), .text(title)]) { $0.int(0) }.first ?? 0
            }
        }

        func control(_ id: UUID, rejectContent: Bool = false, tripAfterFirst: Bool = false,
                     rejectLinks: Bool = false) throws {
            _ = try database.perform {
                try $0.run("""
                    INSERT INTO v2_reg_control(note_id, reject_content, trip_after_first, reject_links)
                    VALUES(?, ?, ?, ?)
                    ON CONFLICT(note_id) DO UPDATE SET
                        reject_content = excluded.reject_content,
                        trip_after_first = excluded.trip_after_first,
                        reject_links = excluded.reject_links;
                    """, params: [.uuid(id), .bool(rejectContent), .bool(tripAfterFirst), .bool(rejectLinks)])
            }
        }

        func installFaults() throws {
            try database.perform {
                try $0.execute("""
                    CREATE TABLE v2_reg_control (
                        note_id TEXT PRIMARY KEY,
                        reject_content INTEGER NOT NULL DEFAULT 0,
                        trip_after_first INTEGER NOT NULL DEFAULT 0,
                        reject_links INTEGER NOT NULL DEFAULT 0
                    );
                    CREATE TABLE v2_reg_body_audit (
                        ordinal INTEGER PRIMARY KEY AUTOINCREMENT,
                        note_id TEXT NOT NULL,
                        document_json BLOB,
                        encrypted_payload BLOB
                    );
                    CREATE TRIGGER v2_reg_reject_body
                    BEFORE UPDATE OF document_json, encrypted_payload ON notes
                    WHEN EXISTS (SELECT 1 FROM v2_reg_control WHERE note_id = NEW.id AND reject_content = 1)
                    BEGIN
                        SELECT RAISE(ABORT, 'V2REG_PRIMARY_BODY_FAILURE');
                    END;
                    CREATE TRIGGER v2_reg_audit_body
                    AFTER UPDATE OF document_json, encrypted_payload ON notes
                    BEGIN
                        INSERT INTO v2_reg_body_audit(note_id, document_json, encrypted_payload)
                        VALUES(NEW.id, NEW.document_json, NEW.encrypted_payload);
                        UPDATE v2_reg_control SET reject_content = 1
                        WHERE note_id = NEW.id AND trip_after_first = 1;
                    END;
                    CREATE TRIGGER v2_reg_reject_link_delete
                    BEFORE DELETE ON note_links
                    WHEN EXISTS (SELECT 1 FROM v2_reg_control WHERE note_id = OLD.source_note_id AND reject_links = 1)
                    BEGIN
                        SELECT RAISE(ABORT, 'V2REG_INCOMING_LINK_FAILURE');
                    END;
                    CREATE TRIGGER v2_reg_reject_link_insert
                    BEFORE INSERT ON note_links
                    WHEN EXISTS (SELECT 1 FROM v2_reg_control WHERE note_id = NEW.source_note_id AND reject_links = 1)
                    BEGIN
                        SELECT RAISE(ABORT, 'V2REG_INCOMING_LINK_FAILURE');
                    END;
                    """)
            }
        }
    }

    @MainActor
    private final class SQLiteWriterGate {
        private var handle: OpaquePointer?
        private var transactionOpen = false

        init(databaseURL: URL) throws {
            var opened: OpaquePointer?
            let rc = sqlite3_open_v2(databaseURL.path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
            guard rc == SQLITE_OK, let opened else {
                if let opened { sqlite3_close(opened) }
                throw Failure("Cannot open isolated SQLite writer gate (\(rc)).")
            }
            handle = opened
            sqlite3_busy_timeout(opened, 2_000)
            do {
                try execute("BEGIN IMMEDIATE;")
                transactionOpen = true
            } catch {
                close()
                throw error
            }
        }

        func release() throws {
            guard transactionOpen else { return }
            try execute("COMMIT;")
            transactionOpen = false
        }

        func close() {
            guard let handle else { return }
            if transactionOpen { _ = sqlite3_exec(handle, "ROLLBACK;", nil, nil, nil) }
            _ = sqlite3_close(handle)
            self.handle = nil
            transactionOpen = false
        }

        private func execute(_ sql: String) throws {
            guard let handle else { throw Failure("Writer gate is closed.") }
            guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
                throw Failure("SQLite writer gate failed: \(String(cString: sqlite3_errmsg(handle))).")
            }
        }
    }

    @MainActor
    private final class NativeDelegate: NSObject, NSTextViewDelegate {
        var textChangeCount = 0
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? AppleNotesTextView else { return }
            textChangeCount += 1
            editor.handleTextDidChange()
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            (notification.object as? AppleNotesTextView)?.handleSelectionDidChange()
        }
    }

    private static func prepareBody(_ state: AppState, id: UUID) throws {
        var completion: Result<Void, Error>?
        let task = Task { @MainActor in
            do {
                for _ in 0..<4 {
                    do {
                        let result = try await state.prepareNoteBodyForPresentation(id: id)
                        if result == .missing { throw Failure("Expected presentation body is missing: \(id).") }
                        if state.cachedNoteBody(for: id) != nil {
                            completion = .success(())
                            return
                        }
                    } catch is CancellationError {
                        // Match the host's identity-keyed restart without hiding cancellation
                        // of this bounded test task itself.
                        try Task.checkCancellation()
                    }
                    await Task.yield()
                }
                throw Failure("Presentation identity did not settle for \(id).")
            } catch {
                completion = .failure(error)
            }
        }
        defer { task.cancel() }
        try waitUntil("real presentation preparation") { completion != nil }
        guard let completion else { throw Failure("Missing preparation completion.") }
        try completion.get()
    }

    private static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw Failure(message) }
    }

    private static func ticket(_ state: AppState, _ id: UUID) throws -> EditorWriteTicket {
        guard let ticket = state.pendingNativeNoteSaveRevisions[id] else {
            throw Failure("Expected actual pending ticket for \(id).")
        }
        return ticket
    }

    private static func waitUntil(_ label: String, timeout: TimeInterval = 4,
                                  _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !(try condition()) {
            guard Date() < deadline else { throw Failure("Timed out waiting for \(label).") }
            _ = RunLoop.current.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.005)))
        }
    }

    private static func pollWithoutRunLoop(_ label: String, timeout: TimeInterval = 3,
                                          _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !(try condition()) {
            guard Date() < deadline else { throw Failure("Timed out at synchronous checkpoint \(label).") }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private static func text(_ document: NoteDocument) -> String {
        document.segments.map(\.plainText).joined(separator: "\n")
    }

    private static func elapsed(_ start: UInt64) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    }

    private static func describe(_ ticket: EditorWriteTicket) -> [String: Any] {
        ["note_id": ticket.noteID.uuidString, "store_epoch": ticket.storeEpoch.uuidString,
         "sequence": String(ticket.sequence)]
    }

    private static func describe(_ outcome: NativeNoteFlushOutcome) -> [String: Any] {
        let entries: [[String: Any]] = outcome.outcomes.map {
            switch $0 {
            case .committed(let receipt, let incoming):
                return ["kind": "committed", "ticket": describe(receipt.ticket),
                        "incoming": String(describing: incoming)]
            case .unconfirmed(let ticket, let failure):
                return ["kind": "unconfirmed", "ticket": describe(ticket),
                        "stage": String(describing: failure.stage), "error": failure.description]
            case .rejected(let ticket, let reason):
                return ["kind": "rejected", "ticket": describe(ticket), "reason": String(describing: reason)]
            }
        }
        return [
            "is_drained": outcome.isDrained,
            "pending_tickets": outcome.pendingRevisions.values.sorted { $0.sequence < $1.sequence }.map(describe),
            "unissued_count": outcome.unissuedDrafts.count,
            "accepted_work_remaining": outcome.acceptedWorkRemaining,
            "incoming_repair_pending": outcome.incomingLinkRepairPending,
            "incoming_repair_failure": outcome.incomingLinkRepairFailure.map { $0.description } ?? "",
            "drain_failure": outcome.drainFailure ?? "",
            "attempted_tickets": outcome.attemptedTickets.sorted { $0.sequence < $1.sequence }.map(describe),
            "outcomes": entries
        ]
    }

    private static func writeReport(_ records: [[String: Any]], expected: Int, output: URL) throws {
        let passed = records.filter { ($0["passed"] as? Bool) == true }.count
        let report: [String: Any] = [
            "schema": "aexus.appstate-regression.v1",
            "generated_at": ISO8601DateFormatter().string(from: Date()),
            "configuration": "debug",
            "expected_cases": expected,
            "completed_cases": records.count,
            "passed_cases": passed,
            "all_passed": records.count == expected && passed == expected,
            "window_policy": "prohibited; no window ordered or activated",
            "cases": records,
            "limitations": [
                "Programmatic native insertion uses actual AppKit/TextKit hooks, not a physical keyboard/full system IME test.",
                "Window content cases use the actual async preparation/pin APIs; transition visuals need Manager UI validation.",
                "Backup-chooser restore, sequence exhaustion and cache-pressure eviction are not exercised by this runner.",
                "Fixtures remain for Manager review/cleanup; no production data path is used."
            ]
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("appstate-regressions.json"), options: .atomic)
    }
}
#endif

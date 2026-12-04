import Foundation
import XCTest
@testable import AexusCore

final class V2Lane01WriteCoalescerTests: XCTestCase {
    func testPendingReplacementKeepsInFlightAndLatestABARevision() throws {
        let database = try CoalescerFixture.database()
        let epoch = UUID()
        let noteID = UUID()
        let first = CoalescerFixture.write(epoch, 1, noteID: noteID, text: "A")
        let middle = CoalescerFixture.write(epoch, 2, noteID: noteID, text: "B")
        let latest = EditorContentWrite(
            ticket: EditorWriteTicket(storeEpoch: epoch, sequence: 3, noteID: noteID),
            document: first.document,
            retainedCostBytes: first.retainedCostBytes
        )
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let probe = CoalescerProbe()
        defer { release.signal() }
        let coalescer = NoteWriteCoalescer(
            storeEpoch: epoch, database: database, maximumCompletions: 2,
            commit: { write in
                probe.enter(write)
                defer { probe.leave() }
                if write.ticket == first.ticket {
                    started.signal()
                    guard release.wait(timeout: .now() + 10) == .success else {
                        XCTFail("In-flight fixture was not released")
                        return CoalescerFixture.failure(write)
                    }
                }
                return CoalescerFixture.success(write)
            }
        )

        CoalescerFixture.assertAccepted(coalescer.submit(first), ticket: first.ticket)
        guard started.wait(timeout: .now() + 5) == .success else {
            XCTFail("First write did not enter the worker")
            return
        }
        CoalescerFixture.assertAccepted(coalescer.submit(middle), ticket: middle.ticket)
        CoalescerFixture.assertAccepted(
            coalescer.submit(latest), ticket: latest.ticket, superseded: middle.ticket
        )
        if case .alreadyOwned(let ticket) = coalescer.submit(first) {
            XCTAssertEqual(ticket, first.ticket)
        } else {
            XCTFail("An accepted in-flight write must not be admitted twice")
        }
        if case .rejected(_, reason: .staleTicket) = coalescer.submit(middle) {} else {
            XCTFail("An obsolete same-note successor was admitted")
        }

        let lease = try coalescer.beginDrain().get()
        XCTAssertTrue(coalescer.takeCompletions().isEmpty)
        if case .rejected(_, reason: .draining) = coalescer.submit(latest) {} else {
            XCTFail("The drain must close ordinary admission")
        }
        release.signal()
        guard assertCompletes({
            let result = try coalescer.drainAccepted(lease)
            XCTAssertEqual(result.outcomes.map(CoalescerFixture.ticket), [first.ticket, latest.ticket])
            XCTAssertEqual(result.attemptedTickets, Set([first.ticket, latest.ticket]))
            XCTAssertFalse(coalescer.hasAcceptedWork)
            try coalescer.endDrain(lease)
            XCTAssertTrue(coalescer.takeCompletions().isEmpty)
        }) else { return }
        XCTAssertEqual(probe.writes.map(\.ticket), [first.ticket, latest.ticket])
        XCTAssertEqual(probe.writes.last?.document, first.document)
        XCTAssertEqual(probe.maximumConcurrentWrites, 1)
    }

    func testInFlightOnlyDrainDoesNotDependOnPausedNotificationDelivery() throws {
        let database = try CoalescerFixture.database()
        let epoch = UUID()
        let first = CoalescerFixture.write(epoch, 1)
        let second = CoalescerFixture.write(epoch, 2)
        let workerStarted = DispatchSemaphore(value: 0)
        let releaseWorker = DispatchSemaphore(value: 0)
        let notificationEntered = DispatchSemaphore(value: 0)
        let notificationDelivered = DispatchSemaphore(value: 0)
        let gate = CoalescerNotificationGate()
        defer {
            releaseWorker.signal()
            Task { await gate.open() }
        }
        let coalescer = NoteWriteCoalescer(
            storeEpoch: epoch, database: database,
            commit: { write in
                if write.ticket == second.ticket {
                    workerStarted.signal()
                    guard releaseWorker.wait(timeout: .now() + 10) == .success else {
                        XCTFail("Second worker was not released")
                        return CoalescerFixture.failure(write)
                    }
                }
                return CoalescerFixture.success(write)
            },
            onCompletion: {
                notificationEntered.signal()
                await gate.wait()
                await MainActor.run { _ = notificationDelivered.signal() }
            }
        )
        CoalescerFixture.assertAccepted(coalescer.submit(first), ticket: first.ticket)
        guard notificationEntered.wait(timeout: .now() + 5) == .success else {
            XCTFail("The first terminal outcome was not published")
            return
        }
        CoalescerFixture.assertAccepted(coalescer.submit(second), ticket: second.ticket)
        guard workerStarted.wait(timeout: .now() + 5) == .success else {
            XCTFail("Second write did not enter the worker")
            return
        }
        let lease = try coalescer.beginDrain().get()
        releaseWorker.signal()
        guard assertCompletes({
            let result = try coalescer.drainAccepted(lease)
            XCTAssertEqual(result.outcomes.map(CoalescerFixture.ticket), [first.ticket, second.ticket])
            XCTAssertEqual(result.attemptedTickets, Set([second.ticket]))
            XCTAssertFalse(coalescer.hasAcceptedWork)
            try coalescer.endDrain(lease)
        }) else { return }
        XCTAssertEqual(notificationDelivered.wait(timeout: .now()), .timedOut)
        XCTAssertTrue(coalescer.takeCompletions().isEmpty)
        Task { await gate.open() }
    }

    func testFailedAcceptedAttemptIsNotRetriedUntilANewDrain() throws {
        let database = try CoalescerFixture.database()
        let epoch = UUID()
        let write = CoalescerFixture.write(epoch, 1)
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let probe = CoalescerProbe()
        defer { release.signal() }
        let coalescer = NoteWriteCoalescer(
            storeEpoch: epoch, database: database, maximumActiveNotes: 1,
            commit: { command in
                let attempt = probe.enter(command)
                defer { probe.leave() }
                if attempt == 1 {
                    started.signal()
                    guard release.wait(timeout: .now() + 10) == .success else {
                        XCTFail("Failure fixture was not released")
                        return CoalescerFixture.failure(command)
                    }
                    return CoalescerFixture.failure(command)
                }
                return CoalescerFixture.success(command)
            }
        )
        CoalescerFixture.assertAccepted(coalescer.submit(write), ticket: write.ticket)
        guard started.wait(timeout: .now() + 5) == .success else {
            XCTFail("Failure fixture did not start")
            return
        }
        let firstLease = try coalescer.beginDrain().get()
        release.signal()
        guard assertCompletes({
            let first = try coalescer.drainAccepted(firstLease)
            XCTAssertEqual(first.attemptedTickets, Set([write.ticket]))
            guard case .unconfirmed(let ticket, _) = try XCTUnwrap(first.outcomes.first) else {
                XCTFail("A failed primary operation produced a durable receipt")
                return
            }
            XCTAssertEqual(ticket, write.ticket)
            XCTAssertThrowsError(try coalescer.commitWhileDraining(write, lease: firstLease)) { error in
                guard case DrainOperationFailure.alreadyAttempted = error else {
                    XCTFail("Expected alreadyAttempted, received \(error)")
                    return
                }
            }
            try coalescer.endDrain(firstLease)
            XCTAssertFalse(coalescer.hasAcceptedWork)
            XCTAssertEqual(probe.writes.count, 1)

            let nextLease = try coalescer.beginDrain().get()
            let earlier = try coalescer.drainAccepted(nextLease)
            XCTAssertTrue(earlier.attemptedTickets.isEmpty)
            XCTAssertTrue(earlier.outcomes.isEmpty)
            let retried = try coalescer.commitWhileDraining(write, lease: nextLease)
            CoalescerFixture.assertCommitted(retried, ticket: write.ticket)
            try coalescer.endDrain(nextLease)
            XCTAssertFalse(coalescer.hasAcceptedWork)
            XCTAssertEqual(probe.writes.map(\.ticket), [write.ticket, write.ticket])
        }) else { return }
    }

    func testFailedInFlightAndSuccessfulSuccessorReclaimAllCapacity() throws {
        let database = try CoalescerFixture.database()
        let epoch = UUID()
        let firstNote = UUID()
        let nextNote = UUID()
        let first = CoalescerFixture.write(epoch, 1, noteID: firstNote)
        let successor = CoalescerFixture.write(epoch, 2, noteID: firstNote)
        let next = CoalescerFixture.write(epoch, 3, noteID: nextNote)
        let nextSuccessor = CoalescerFixture.write(epoch, 4, noteID: nextNote)
        let firstStarted = DispatchSemaphore(value: 0)
        let releaseFirst = DispatchSemaphore(value: 0)
        let nextStarted = DispatchSemaphore(value: 0)
        let releaseNext = DispatchSemaphore(value: 0)
        let probe = CoalescerProbe()
        defer {
            releaseFirst.signal()
            releaseNext.signal()
        }
        let coalescer = NoteWriteCoalescer(
            storeEpoch: epoch, database: database, maximumActiveNotes: 1,
            maximumRetainedInputBytes: 8192,
            maximumRetainedCompletionBytes: 8192,
            maximumCompletions: 2,
            commit: { write in
                probe.enter(write)
                defer { probe.leave() }
                if write.ticket == first.ticket {
                    firstStarted.signal()
                    guard releaseFirst.wait(timeout: .now() + 10) == .success else {
                        XCTFail("Failed predecessor fixture was not released")
                        return CoalescerFixture.failure(write)
                    }
                    return CoalescerFixture.failure(write)
                }
                if write.ticket == next.ticket {
                    nextStarted.signal()
                    guard releaseNext.wait(timeout: .now() + 10) == .success else {
                        XCTFail("Capacity reclamation fixture was not released")
                        return CoalescerFixture.failure(write)
                    }
                }
                return CoalescerFixture.success(write)
            }
        )

        CoalescerFixture.assertAccepted(coalescer.submit(first), ticket: first.ticket)
        guard firstStarted.wait(timeout: .now() + 5) == .success else {
            XCTFail("Failed predecessor did not start")
            return
        }
        CoalescerFixture.assertAccepted(coalescer.submit(successor), ticket: successor.ticket)
        let firstLease = try coalescer.beginDrain().get()
        releaseFirst.signal()
        guard assertCompletes({
            // Nothing consumes A's failure before the already-accepted B succeeds.
            let result = try coalescer.drainAccepted(firstLease)
            XCTAssertEqual(
                result.outcomes,
                [CoalescerFixture.failure(first), CoalescerFixture.success(successor)]
            )
            XCTAssertEqual(result.attemptedTickets, Set([first.ticket, successor.ticket]))
            XCTAssertFalse(coalescer.hasAcceptedWork)
            try coalescer.endDrain(firstLease)
            XCTAssertTrue(coalescer.takeCompletions().isEmpty)
        }) else { return }

        // A different key proves retirement; two simultaneous 4096-byte inputs and
        // outcomes exercise every reclaimed slot and both exact payload budgets.
        CoalescerFixture.assertAccepted(coalescer.submit(next), ticket: next.ticket)
        guard nextStarted.wait(timeout: .now() + 5) == .success else {
            XCTFail("The retired failure or receipt still occupies the sole key")
            return
        }
        CoalescerFixture.assertAccepted(coalescer.submit(nextSuccessor), ticket: nextSuccessor.ticket)
        let nextLease = try coalescer.beginDrain().get()
        releaseNext.signal()
        guard assertCompletes({
            let result = try coalescer.drainAccepted(nextLease)
            XCTAssertEqual(
                result.outcomes,
                [CoalescerFixture.success(next), CoalescerFixture.success(nextSuccessor)]
            )
            XCTAssertEqual(result.attemptedTickets, Set([next.ticket, nextSuccessor.ticket]))
            XCTAssertFalse(coalescer.hasAcceptedWork)
            try coalescer.endDrain(nextLease)
            XCTAssertTrue(coalescer.takeCompletions().isEmpty)
        }) else { return }
        XCTAssertEqual(
            probe.writes.map(\.ticket), [first.ticket, successor.ticket, next.ticket, nextSuccessor.ticket]
        )
        XCTAssertEqual(probe.maximumConcurrentWrites, 1)
    }

    func testConfirmedDeletionRetiresFailedWriteAndReclaimsCapacityExactlyOnce() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("V2Lane01Lifecycle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try CoalescerFixture.database()
        let repository = NoteRepository(
            database: database,
            attachmentStore: AttachmentStore(
                baseURL: directory,
                attachmentsRootURL: directory.appendingPathComponent("Attachments", isDirectory: true)
            )
        )
        let deletedNote = try repository.createNote(document: .fromPlainText("Before deletion"))
        let survivingNote = try repository.createNote(document: .fromPlainText("Before successor"))
        let epoch = UUID()
        let first = CoalescerFixture.write(epoch, 1, noteID: deletedNote.id, text: "Unconfirmed edit")
        let blocked = CoalescerFixture.write(epoch, 2, noteID: survivingNote.id)
        let next = CoalescerFixture.write(epoch, 3, noteID: survivingNote.id, text: "First successor")
        let nextSuccessor = CoalescerFixture.write(
            epoch, 4, noteID: survivingNote.id, text: "Latest successor"
        )
        try database.inTransaction { conn in
            try conn.run(
                """
                CREATE TRIGGER coalescer_reject_deleted_draft
                BEFORE UPDATE OF document_json ON notes
                WHEN NEW.id = '\(deletedNote.id.uuidString)'
                BEGIN
                    SELECT RAISE(ABORT, 'coalescer lifecycle fixture');
                END;
                """
            )
        }

        let firstStarted = DispatchSemaphore(value: 0)
        let releaseFirst = DispatchSemaphore(value: 0)
        let nextStarted = DispatchSemaphore(value: 0)
        let releaseNext = DispatchSemaphore(value: 0)
        let successorStarted = DispatchSemaphore(value: 0)
        let releaseSuccessor = DispatchSemaphore(value: 0)
        let probe = CoalescerProbe()
        defer {
            releaseFirst.signal()
            releaseNext.signal()
            releaseSuccessor.signal()
        }
        let coalescer = NoteWriteCoalescer(
            storeEpoch: epoch, database: database, maximumActiveNotes: 1,
            maximumRetainedInputBytes: 8192,
            maximumRetainedCompletionBytes: 8192,
            maximumCompletions: 2,
            commit: { write in
                probe.enter(write)
                defer { probe.leave() }
                if write.ticket == first.ticket {
                    firstStarted.signal()
                    guard releaseFirst.wait(timeout: .now() + 10) == .success else {
                        XCTFail("Deleted-note failure fixture was not released")
                        return CoalescerFixture.failure(write)
                    }
                }
                if write.ticket == next.ticket {
                    nextStarted.signal()
                    guard releaseNext.wait(timeout: .now() + 10) == .success else {
                        XCTFail("Reclaimed input fixture was not released")
                        return CoalescerFixture.failure(write)
                    }
                }
                if write.ticket == nextSuccessor.ticket {
                    successorStarted.signal()
                    guard releaseSuccessor.wait(timeout: .now() + 10) == .success else {
                        XCTFail("Reclaimed completion fixture was not released")
                        return CoalescerFixture.failure(write)
                    }
                }
                return repository.saveEditorContent(write)
            }
        )

        CoalescerFixture.assertAccepted(coalescer.submit(first), ticket: first.ticket)
        guard firstStarted.wait(timeout: .now() + 5) == .success else {
            XCTFail("Deleted-note failure fixture did not start")
            return
        }
        let firstLease = try coalescer.beginDrain().get()
        guard assertCompletes({
            XCTAssertThrowsError(
                try coalescer.retireFailedWriteAfterConfirmedLifecycleChange(
                    noteID: deletedNote.id, lease: firstLease
                )
            ) { error in
                guard case DrainOperationFailure.acceptedWorkRemaining = error else {
                    XCTFail("Expected acceptedWorkRemaining, received \(error)")
                    return
                }
            }
            XCTAssertTrue(coalescer.hasAcceptedWork)
        }) else { return }

        releaseFirst.signal()
        guard assertCompletes({
            let result = try coalescer.drainAccepted(firstLease)
            XCTAssertEqual(result.outcomes.count, 1)
            if case .unconfirmed(let ticket, let failure) = try XCTUnwrap(result.outcomes.first) {
                XCTAssertEqual(ticket, first.ticket)
                XCTAssertEqual(failure.stage, .primaryTransaction)
                XCTAssertFalse(failure.description.isEmpty)
            } else {
                XCTFail("The injected repository failure produced a durable receipt")
            }
            XCTAssertEqual(result.attemptedTickets, Set([first.ticket]))
            XCTAssertFalse(coalescer.hasAcceptedWork)
            try coalescer.endDrain(firstLease)
            XCTAssertTrue(coalescer.takeCompletions().isEmpty)
            XCTAssertEqual(
                try XCTUnwrap(repository.fetchNote(id: deletedNote.id)).document,
                deletedNote.document
            )
        }) else { return }

        // The outcome has transferred, but the failed input still owns the sole key.
        if case .rejected(let ticket, reason: .activeKeyLimit) = coalescer.submit(blocked) {
            XCTAssertEqual(ticket, blocked.ticket)
        } else {
            XCTFail("A retained failure released its key before confirmed deletion")
        }

        let retirementLease = try coalescer.beginDrain().get()
        guard assertCompletes({
            let result = try coalescer.drainAccepted(retirementLease)
            XCTAssertTrue(result.outcomes.isEmpty)
            XCTAssertTrue(result.attemptedTickets.isEmpty)

            try repository.permanentlyDeleteNote(id: deletedNote.id)
            let remaining = try repository.fetchNote(id: deletedNote.id)
            XCTAssertNil(remaining)
            guard remaining == nil else {
                try coalescer.endDrain(retirementLease)
                return
            }

            // An expired token must not retire the failure under the new lease.
            XCTAssertThrowsError(
                try coalescer.retireFailedWriteAfterConfirmedLifecycleChange(
                    noteID: deletedNote.id, lease: firstLease
                )
            ) { error in
                guard case DrainOperationFailure.invalidLease = error else {
                    XCTFail("Expected invalidLease, received \(error)")
                    return
                }
            }
            XCTAssertEqual(
                try coalescer.retireFailedWriteAfterConfirmedLifecycleChange(
                    noteID: deletedNote.id, lease: retirementLease
                ),
                first.ticket
            )
            XCTAssertNil(
                try coalescer.retireFailedWriteAfterConfirmedLifecycleChange(
                    noteID: deletedNote.id, lease: retirementLease
                )
            )
            try coalescer.endDrain(retirementLease)
            XCTAssertTrue(coalescer.takeCompletions().isEmpty)
        }) else { return }

        // A different note and its successor fill both exact 8192-byte budgets.
        CoalescerFixture.assertAccepted(coalescer.submit(next), ticket: next.ticket)
        guard nextStarted.wait(timeout: .now() + 5) == .success else {
            XCTFail("Retirement did not reclaim the sole active key")
            return
        }
        CoalescerFixture.assertAccepted(coalescer.submit(nextSuccessor), ticket: nextSuccessor.ticket)

        // Replacing the pending 4096-byte input with 8192 bytes must exceed the limit.
        let oversizedReplacement = CoalescerFixture.write(
            epoch, 5, noteID: survivingNote.id, cost: 8192
        )
        if case .rejected(_, reason: .inputBudget) = coalescer.submit(oversizedReplacement) {} else {
            XCTFail("Repeated retirement incorrectly reduced retained input accounting")
        }

        releaseNext.signal()
        guard successorStarted.wait(timeout: .now() + 5) == .success else {
            XCTFail("The accepted successor did not start")
            return
        }

        // C's undelivered result plus in-flight D still reserve both completion slots.
        let extra = CoalescerFixture.write(epoch, 6, noteID: survivingNote.id)
        if case .rejected(_, reason: .completionBudget) = coalescer.submit(extra) {} else {
            XCTFail("Retirement incorrectly reduced completion reservations")
        }

        let finalLease = try coalescer.beginDrain().get()
        releaseSuccessor.signal()
        guard assertCompletes({
            let result = try coalescer.drainAccepted(finalLease)
            XCTAssertEqual(
                result.outcomes.map(CoalescerFixture.ticket), [next.ticket, nextSuccessor.ticket]
            )
            for (outcome, ticket) in zip(result.outcomes, [next.ticket, nextSuccessor.ticket]) {
                CoalescerFixture.assertCommitted(outcome, ticket: ticket)
            }
            // C was already terminal when this lease captured its active attempts.
            XCTAssertEqual(result.attemptedTickets, Set([nextSuccessor.ticket]))
            XCTAssertFalse(coalescer.hasAcceptedWork)
            try coalescer.endDrain(finalLease)
            XCTAssertTrue(coalescer.takeCompletions().isEmpty)
            XCTAssertEqual(
                try XCTUnwrap(repository.fetchNote(id: survivingNote.id)).document,
                nextSuccessor.document
            )
            XCTAssertNil(try repository.fetchNote(id: deletedNote.id))
        }) else { return }

        XCTAssertEqual(
            probe.writes.map(\.ticket), [first.ticket, next.ticket, nextSuccessor.ticket]
        )
        XCTAssertEqual(probe.maximumConcurrentWrites, 1)
    }

    func testUndeliveredMailboxIsBoundedByBothSlotsAndPayloadReservation() throws {
        let database = try CoalescerFixture.database()
        for limits in [(count: 8, bytes: 8192), (count: 2, bytes: 32768)] {
            let epoch = UUID()
            let first = CoalescerFixture.write(epoch, 1)
            let second = CoalescerFixture.write(epoch, 2)
            let third = CoalescerFixture.write(epoch, 3)
            let available = DispatchSemaphore(value: 0)
            let coalescer = NoteWriteCoalescer(
                storeEpoch: epoch, database: database,
                maximumRetainedCompletionBytes: limits.bytes,
                maximumCompletions: limits.count,
                commit: { CoalescerFixture.success($0) },
                onCompletion: { available.signal() }
            )
            CoalescerFixture.assertAccepted(coalescer.submit(first), ticket: first.ticket)
            guard available.wait(timeout: .now() + 5) == .success else {
                XCTFail("First completion was not stored")
                return
            }
            CoalescerFixture.assertAccepted(coalescer.submit(second), ticket: second.ticket)
            guard available.wait(timeout: .now() + 5) == .success else {
                XCTFail("Second completion was not stored")
                return
            }
            if case .rejected(_, reason: .completionBudget) = coalescer.submit(third) {} else {
                XCTFail("An unconsumed mailbox exceeded its configured reservation")
            }
            XCTAssertEqual(
                coalescer.takeCompletions().map(CoalescerFixture.ticket), [first.ticket, second.ticket]
            )
            XCTAssertTrue(coalescer.takeCompletions().isEmpty)
            CoalescerFixture.assertAccepted(coalescer.submit(third), ticket: third.ticket)
            guard assertCompletes({
                let lease = try coalescer.beginDrain().get()
                let result = try coalescer.drainAccepted(lease)
                XCTAssertEqual(result.outcomes.map(CoalescerFixture.ticket), [third.ticket])
                try coalescer.endDrain(lease)
            }) else { return }
        }
    }

    func testOversizedDirectCommitRetiresOldFailureWithoutOccupyingQueueCapacity() throws {
        let database = try CoalescerFixture.database()
        let epoch = UUID()
        let noteID = UUID()
        let failed = CoalescerFixture.write(epoch, 1, noteID: noteID)
        let oversized = CoalescerFixture.write(
            epoch, 2, noteID: noteID, text: String(repeating: "large", count: 1000), cost: 32768
        )
        let other = CoalescerFixture.write(epoch, 3)
        let available = DispatchSemaphore(value: 0)
        let probe = CoalescerProbe()
        let coalescer = NoteWriteCoalescer(
            storeEpoch: epoch, database: database, maximumActiveNotes: 1,
            maximumRetainedInputBytes: 4096, maximumCompletions: 1,
            commit: { write in
                probe.enter(write)
                defer { probe.leave() }
                return write.ticket == failed.ticket
                    ? CoalescerFixture.failure(write) : CoalescerFixture.success(write)
            },
            onCompletion: { available.signal() }
        )
        CoalescerFixture.assertAccepted(coalescer.submit(failed), ticket: failed.ticket)
        guard available.wait(timeout: .now() + 5) == .success else {
            XCTFail("Failed input was not retained")
            return
        }
        XCTAssertEqual(coalescer.takeCompletions().count, 1)
        if case .rejected(_, reason: .activeKeyLimit) = coalescer.submit(other) {} else {
            XCTFail("A retained failure must continue occupying its key")
        }
        if case .rejected(_, reason: .inputBudget) = coalescer.submit(oversized) {} else {
            XCTFail("Oversized drafts must remain caller-owned before an exclusive drain")
        }
        guard assertCompletes({
            let lease = try coalescer.beginDrain().get()
            let previous = try coalescer.drainAccepted(lease)
            XCTAssertTrue(previous.attemptedTickets.isEmpty)
            let result = try coalescer.commitWhileDraining(oversized, lease: lease)
            CoalescerFixture.assertCommitted(result, ticket: oversized.ticket)
            try coalescer.endDrain(lease)
            XCTAssertTrue(coalescer.takeCompletions().isEmpty)
            XCTAssertFalse(coalescer.hasAcceptedWork)

            CoalescerFixture.assertAccepted(coalescer.submit(other), ticket: other.ticket)
            let finalLease = try coalescer.beginDrain().get()
            let final = try coalescer.drainAccepted(finalLease)
            XCTAssertEqual(final.outcomes.map(CoalescerFixture.ticket), [other.ticket])
            try coalescer.endDrain(finalLease)
        }) else { return }
        XCTAssertEqual(probe.writes.map(\.ticket), [failed.ticket, oversized.ticket, other.ticket])
        let savedOversized = try XCTUnwrap(probe.writes.dropFirst().first)
        XCTAssertEqual(savedOversized.document, oversized.document)
    }

    func testWorkerWriterWrongPhaseAndStaleLeaseFailWithoutWaiting() throws {
        let database = try CoalescerFixture.database()
        let epoch = UUID()
        let write = CoalescerFixture.write(epoch, 1)
        let reference = CoalescerWeakReference()
        let coalescer = NoteWriteCoalescer(
            storeEpoch: epoch, database: database,
            commit: { command in
                guard let current = reference.get() else {
                    XCTFail("Coordinator lifetime ended during accepted work")
                    return CoalescerFixture.failure(command)
                }
                if case .failure(.workerContext) = current.beginDrain() {} else {
                    XCTFail("A worker cannot synchronously drain itself")
                }
                return CoalescerFixture.success(command)
            }
        )
        reference.set(coalescer)
        let lease = try coalescer.beginDrain().get()
        guard assertCompletes({
            XCTAssertThrowsError(try coalescer.commitWhileDraining(write, lease: lease)) { error in
                guard case DrainOperationFailure.acceptedWorkRemaining = error else {
                    XCTFail("Expected the accepted-drain phase, received \(error)")
                    return
                }
            }
            try database.perform { _ in
                if case .failure(.writerContext) = coalescer.beginDrain() {} else {
                    XCTFail("A database writer cannot wait on its own dependency")
                }
                XCTAssertThrowsError(try coalescer.drainAccepted(lease)) { error in
                    guard case DrainOperationFailure.writerContext = error else {
                        XCTFail("Expected writerContext, received \(error)")
                        return
                    }
                }
                XCTAssertThrowsError(try coalescer.commitWhileDraining(write, lease: lease)) { error in
                    guard case DrainOperationFailure.writerContext = error else {
                        XCTFail("Expected writerContext, received \(error)")
                        return
                    }
                }
                XCTAssertThrowsError(try coalescer.endDrain(lease))
            }
            _ = try coalescer.drainAccepted(lease)
            CoalescerFixture.assertCommitted(
                try coalescer.commitWhileDraining(write, lease: lease), ticket: write.ticket
            )
            try coalescer.endDrain(lease)
            XCTAssertThrowsError(try coalescer.drainAccepted(lease)) { error in
                guard case DrainOperationFailure.invalidLease = error else {
                    XCTFail("Expected invalidLease, received \(error)")
                    return
                }
            }
            XCTAssertThrowsError(try coalescer.endDrain(lease))
        }) else { return }
    }

    func testDifferentNotesMayArriveOutOfGlobalSequenceOrder() throws {
        let database = try CoalescerFixture.database()
        let epoch = UUID()
        let newer = CoalescerFixture.write(epoch, 20)
        let earlier = CoalescerFixture.write(epoch, 19)
        let stale = CoalescerFixture.write(epoch, 18, noteID: newer.ticket.noteID)
        let wrongEpoch = CoalescerFixture.write(UUID(), 21)
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let coalescer = NoteWriteCoalescer(
            storeEpoch: epoch, database: database,
            commit: { write in
                if write.ticket == newer.ticket {
                    started.signal()
                    guard release.wait(timeout: .now() + 10) == .success else {
                        XCTFail("Out-of-order fixture was not released")
                        return CoalescerFixture.failure(write)
                    }
                }
                return CoalescerFixture.success(write)
            }
        )
        CoalescerFixture.assertAccepted(coalescer.submit(newer), ticket: newer.ticket)
        guard started.wait(timeout: .now() + 5) == .success else {
            XCTFail("The first note did not start")
            return
        }
        CoalescerFixture.assertAccepted(coalescer.submit(earlier), ticket: earlier.ticket)
        if case .rejected(_, reason: .staleTicket) = coalescer.submit(stale) {} else {
            XCTFail("A stale active-note ticket was accepted")
        }
        if case .rejected(_, reason: .wrongEpoch) = coalescer.submit(wrongEpoch) {} else {
            XCTFail("A ticket from another store lifetime was accepted")
        }
        let lease = try coalescer.beginDrain().get()
        release.signal()
        _ = assertCompletes {
            let result = try coalescer.drainAccepted(lease)
            XCTAssertEqual(result.outcomes.map(CoalescerFixture.ticket), [newer.ticket, earlier.ticket])
            try coalescer.endDrain(lease)
        }
    }

    @discardableResult
    private func assertCompletes(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ work: @escaping @Sendable () throws -> Void
    ) -> Bool {
        let finished = expectation(description: "coalescer operation completed")
        DispatchQueue.global(qos: .userInitiated).async {
            defer { finished.fulfill() }
            do { try work() }
            catch { XCTFail("Unexpected coordinator failure: \(error)", file: file, line: line) }
        }
        let result = XCTWaiter.wait(for: [finished], timeout: 10)
        XCTAssertEqual(result, .completed, file: file, line: line)
        return result == .completed
    }
}

private enum CoalescerFixture {
    static func database() throws -> DatabaseManager {
        try DatabaseManager(databaseURL: URL(fileURLWithPath: ":memory:"), maximumReaderCount: 0)
    }

    static func write(
        _ epoch: UUID, _ sequence: UInt64, noteID: UUID = UUID(),
        text: String = "Fixture", cost: Int = 4096
    ) -> EditorContentWrite {
        EditorContentWrite(
            ticket: EditorWriteTicket(storeEpoch: epoch, sequence: sequence, noteID: noteID),
            document: .fromPlainText(text), retainedCostBytes: cost
        )
    }

    static func success(_ write: EditorContentWrite) -> EditorContentOutcome {
        .committed(
            DurableNoteContentReceipt(
                ticket: write.ticket, committedAt: Date(timeIntervalSince1970: 100),
                content: NoteContentProjection(
                    title: "Fixture", snippet: "Fixture", plainText: "Fixture", tags: [],
                    hasChecklist: false, hasAttachments: false, hasTables: false,
                    hasSketches: false, hasLinks: false, hasMath: false,
                    wordCount: 1, characterCount: 7, thumbnailAttachmentID: nil
                ),
                changes: []
            ),
            incoming: .notRequired
        )
    }

    static func failure(_ write: EditorContentWrite) -> EditorContentOutcome {
        .unconfirmed(
            write.ticket,
            EditorWriteFailure(stage: .primaryTransaction, description: "Injected commit failure")
        )
    }

    static func ticket(_ outcome: EditorContentOutcome) -> EditorWriteTicket {
        switch outcome {
        case .committed(let receipt, _): return receipt.ticket
        case .unconfirmed(let ticket, _), .rejected(let ticket, _): return ticket
        }
    }

    static func assertAccepted(
        _ admission: EditorWriteAdmission, ticket: EditorWriteTicket,
        superseded: EditorWriteTicket? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard case .accepted(let accepted, let old) = admission else {
            XCTFail("Expected acceptance, received \(admission)", file: file, line: line)
            return
        }
        XCTAssertEqual(accepted, ticket, file: file, line: line)
        XCTAssertEqual(old, superseded, file: file, line: line)
    }

    static func assertCommitted(
        _ outcome: EditorContentOutcome, ticket: EditorWriteTicket,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard case .committed(let receipt, _) = outcome else {
            XCTFail("Expected durable receipt, received \(outcome)", file: file, line: line)
            return
        }
        XCTAssertEqual(receipt.ticket, ticket, file: file, line: line)
    }
}

private final class CoalescerProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [EditorContentWrite] = []
    private var active = 0
    private var peak = 0

    @discardableResult
    func enter(_ write: EditorContentWrite) -> Int {
        lock.lock()
        defer { lock.unlock() }
        active += 1
        peak = max(peak, active)
        recorded.append(write)
        return recorded.count
    }

    func leave() {
        lock.lock()
        active -= 1
        lock.unlock()
    }

    var writes: [EditorContentWrite] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    var maximumConcurrentWrites: Int {
        lock.lock()
        defer { lock.unlock() }
        return peak
    }
}

private actor CoalescerNotificationGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume() }
    }
}

private final class CoalescerWeakReference: @unchecked Sendable {
    private let lock = NSLock()
    private weak var value: NoteWriteCoalescer?

    func set(_ value: NoteWriteCoalescer) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func get() -> NoteWriteCoalescer? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

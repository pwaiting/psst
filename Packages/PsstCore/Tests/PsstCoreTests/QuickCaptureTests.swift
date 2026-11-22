import Foundation
import Testing
@testable import PsstCore

@MainActor
@Suite final class QuickCaptureTests {
    let itemStorage = InMemoryItemStorage()
    let draftStorage = InMemoryDraftStorage()

    func makeCapture() throws -> (QuickCapture, ItemStore) {
        let store = try ItemStore(storage: itemStorage)
        return (QuickCapture(store: store, draftStorage: draftStorage), store)
    }

    // MARK: - CaptureDraft

    @Test func blankOrWhitespaceTextIsNotACapture() {
        #expect(!CaptureDraft(text: "").isCapturable)
        #expect(!CaptureDraft(text: "  \n\t ").isCapturable)
        #expect(CaptureDraft(text: " a ").isCapturable)
    }

    @Test func priorityDefaultsToNormal() {
        #expect(CaptureDraft().priority == .normal)
        #expect(CaptureDraft(text: "x").priority == .normal)
    }

    @Test func textIsStoredVerbatim() {
        let text = "  keep my spacing\n and line breaks  "
        #expect(CaptureDraft(text: text).text == text)
    }

    @Test func hasDraftOnlyForNonBlankText() throws {
        let (capture, _) = try makeCapture()
        #expect(!capture.hasDraft)
        capture.setText("   ")
        #expect(!capture.hasDraft)
        capture.setText("call Sam")
        #expect(capture.hasDraft)
    }

    // MARK: - Saving

    @Test func submitSavesTheItemAndClearsTheDraft() throws {
        let (capture, store) = try makeCapture()
        capture.setText("Buy milk")
        capture.setPriority(.urgent)

        let outcome = capture.submit()

        guard case .saved(let item) = outcome else {
            Issue.record("expected saved, got \(outcome)")
            return
        }
        #expect(item.title == "Buy milk")
        #expect(item.priority == .urgent)
        #expect(itemStorage.saved?.items.map(\.title) == ["Buy milk"])
        #expect(store.items.count == 1)
        #expect(capture.draft.text == "")
        #expect(draftStorage.saved == nil)
        #expect(!capture.hasDraft)
    }

    @Test func blankSubmitSavesNothingAndChangesNothing() throws {
        let (capture, store) = try makeCapture()
        capture.setText("  \n ")
        #expect(capture.submit() == .nothingToSave)
        #expect(store.items.isEmpty)
        #expect(capture.draft.text == "  \n ")
    }

    @Test func submitStoresTextVerbatim() throws {
        let (capture, store) = try makeCapture()
        capture.setText("  two\nlines  ")
        capture.submit()
        #expect(store.items.first?.title == "  two\nlines  ")
    }

    // MARK: - Drafts survive

    @Test func textIsKeptOnEveryChange() throws {
        let (capture, _) = try makeCapture()
        capture.setText("rem")
        #expect(draftStorage.saved == "rem")
        capture.setText("remember")
        #expect(draftStorage.saved == "remember")
        capture.setText("")
        #expect(draftStorage.saved == nil)
    }

    @Test func dismissingWithTextKeepsTheDraft() throws {
        let (capture, store) = try makeCapture()
        capture.setText("half a thought")
        capture.dismiss()
        #expect(capture.draft.text == "half a thought")
        #expect(draftStorage.saved == "half a thought")
        #expect(capture.hasDraft)
        #expect(store.items.isEmpty)
    }

    @Test func aKeptDraftComesBackWithPriorityResetToNormal() throws {
        let (capture, store) = try makeCapture()
        capture.open()
        capture.setText("half a thought")
        capture.setPriority(.urgent)
        capture.dismiss()

        capture.open()
        #expect(capture.draft.text == "half a thought")
        #expect(capture.draft.priority == .normal)

        // And after a quit: a new session reads the kept text from disk.
        let relaunched = QuickCapture(store: store, draftStorage: draftStorage)
        #expect(relaunched.draft.text == "half a thought")
        #expect(relaunched.draft.priority == .normal)
        #expect(relaunched.hasDraft)
    }

    @Test func draftSurvivesAFailedItemSave() throws {
        let (capture, store) = try makeCapture()
        capture.setText("must not lose this")
        itemStorage.failSaves = true

        #expect(capture.submit() == .saveFailed)

        #expect(store.lastSaveError != nil)
        #expect(capture.draft.text == "must not lose this")
        #expect(draftStorage.saved == "must not lose this")
        #expect(capture.hasDraft)
    }

    @Test func retryingAfterAFailedSaveDoesNotAddTheItemTwice() throws {
        let (capture, store) = try makeCapture()
        capture.setText("once only")
        itemStorage.failSaves = true
        #expect(capture.submit() == .saveFailed)
        #expect(capture.submit() == .saveFailed)
        #expect(store.items.count == 1)

        itemStorage.failSaves = false
        let outcome = capture.submit()

        guard case .saved = outcome else {
            Issue.record("expected saved, got \(outcome)")
            return
        }
        #expect(store.items.count == 1)
        #expect(itemStorage.saved?.items.map(\.title) == ["once only"])
        #expect(draftStorage.saved == nil)
        #expect(capture.draft.text == "")
    }

    @Test func retryUsesWhatIsInTheBoxNow() throws {
        let (capture, store) = try makeCapture()
        capture.setText("first wording")
        itemStorage.failSaves = true
        capture.submit()

        capture.setText("better wording")
        capture.setPriority(.alert)
        itemStorage.failSaves = false
        capture.submit()

        #expect(store.items.count == 1)
        #expect(itemStorage.saved?.items.first?.title == "better wording")
        #expect(itemStorage.saved?.items.first?.priority == .alert)
    }

    @Test func aFailedDraftWriteKeepsTheTextInMemoryAndRetries() throws {
        let (capture, _) = try makeCapture()
        draftStorage.failSaves = true
        capture.setText("typing")
        #expect(capture.lastDraftError != nil)
        #expect(capture.draft.text == "typing")

        draftStorage.failSaves = false
        capture.dismiss()
        #expect(capture.lastDraftError == nil)
        #expect(draftStorage.saved == "typing")
    }

    @Test func aFailedDraftClearDoesNotLoseTheSavedItem() throws {
        let (capture, store) = try makeCapture()
        capture.setText("saved item")
        draftStorage.failSaves = true
        guard case .saved = capture.submit() else {
            Issue.record("the item was written, so this is a save")
            return
        }
        #expect(itemStorage.saved?.items.map(\.title) == ["saved item"])
        #expect(store.items.count == 1)
    }

    // MARK: - File storage

    @Test func fileDraftStorageRoundTripsAndForgets() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("psst-draft-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = FileDraftStorage(fileURL: folder.appendingPathComponent("capture-draft.txt"))

        #expect(storage.load() == nil)
        try storage.save("  line one\nline two  ")
        #expect(storage.load() == "  line one\nline two  ")
        try storage.save(nil)
        #expect(storage.load() == nil)
        try storage.save(nil)
    }
}

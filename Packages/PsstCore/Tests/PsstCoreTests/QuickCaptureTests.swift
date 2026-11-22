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
        #expect(draftStorage.saved?.text == "rem")
        capture.setText("remember")
        #expect(draftStorage.saved?.text == "remember")
        capture.setText("")
        #expect(draftStorage.saved == nil)
    }

    @Test func dismissingWithTextKeepsTheDraft() throws {
        let (capture, store) = try makeCapture()
        capture.setText("half a thought")
        capture.dismiss()
        #expect(capture.draft.text == "half a thought")
        #expect(draftStorage.saved?.text == "half a thought")
        #expect(capture.hasDraft)
        #expect(store.items.isEmpty)
    }

    @Test func aKeptDraftComesBackWithItsPriority() throws {
        let (capture, store) = try makeCapture()
        capture.open()
        capture.setText("half a thought")
        capture.setPriority(.urgent)
        capture.dismiss()

        capture.open()
        #expect(capture.draft.text == "half a thought")
        #expect(capture.draft.priority == .urgent)

        // And after a quit: a new session reads text and priority from disk.
        let relaunched = QuickCapture(store: store, draftStorage: draftStorage)
        #expect(relaunched.draft.text == "half a thought")
        #expect(relaunched.draft.priority == .urgent)
        #expect(relaunched.hasDraft)
    }

    @Test func priorityResetsToNormalOnlyWhenThereIsNoDraft() throws {
        let (capture, _) = try makeCapture()
        capture.open()
        capture.setPriority(.urgent)
        capture.dismiss()          // nothing typed: no draft

        capture.open()
        #expect(capture.draft.priority == .normal)

        capture.setText("x")
        capture.setPriority(.alert)
        capture.setText("   ")     // whitespace only is no draft either
        capture.dismiss()
        capture.open()
        #expect(capture.draft.priority == .normal)
    }

    @Test func aSavedCaptureLeavesNoPriorityBehind() throws {
        let (capture, _) = try makeCapture()
        capture.setText("urgent thing")
        capture.setPriority(.urgent)
        capture.submit()
        capture.open()
        #expect(capture.draft.priority == .normal)
        #expect(draftStorage.saved == nil)
    }

    @Test func priorityChangesAreKeptOnDisk() throws {
        let (capture, _) = try makeCapture()
        capture.setText("x")
        capture.setPriority(.alert)
        #expect(draftStorage.saved == StoredDraft(text: "x", priority: .alert))
    }

    @Test func draftSurvivesAFailedItemSave() throws {
        let (capture, store) = try makeCapture()
        capture.setText("must not lose this")
        itemStorage.failSaves = true

        #expect(capture.submit() == .saveFailed)

        #expect(store.lastSaveError != nil)
        #expect(capture.draft.text == "must not lose this")
        #expect(draftStorage.saved?.text == "must not lose this")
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
        #expect(draftStorage.saved?.text == "typing")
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

    // MARK: - A failed save that later succeeds

    @Test func aLaterSuccessfulSaveClearsTheDraftSoReturnCannotDuplicate() throws {
        let (capture, store) = try makeCapture()
        capture.setText("buy stamps")
        itemStorage.failSaves = true
        #expect(capture.submit() == .saveFailed)
        #expect(draftStorage.saved?.pendingItemID != nil)
        let item = try #require(store.items.first)

        // The disk recovers; an unrelated change (Done) writes everything out.
        itemStorage.failSaves = false
        store.complete(item.id)

        #expect(itemStorage.saved?.items.map(\.title) == ["buy stamps"])
        #expect(capture.draft.text == "")
        #expect(!capture.hasDraft)
        #expect(draftStorage.saved == nil)
        #expect(capture.submit() == .nothingToSave)
        #expect(store.items.count == 1)
    }

    @Test func aLaterSaveKeepsTheDraftIfTheTextChangedSinceAndDropsTheLink() throws {
        let (capture, store) = try makeCapture()
        capture.setText("buy stamps")
        itemStorage.failSaves = true
        capture.submit()
        capture.setText("buy stamps and envelopes")

        itemStorage.failSaves = false
        store.retrySave()

        #expect(itemStorage.saved?.items.map(\.title) == ["buy stamps"])
        #expect(capture.draft.text == "buy stamps and envelopes")
        #expect(draftStorage.saved == StoredDraft(text: "buy stamps and envelopes"))
    }

    @Test func onceTheLinkedItemIsOnDiskANewCaptureNeverOverwritesIt() throws {
        let (capture, store) = try makeCapture()
        capture.setText("old item")
        capture.setPriority(.alert)
        itemStorage.failSaves = true
        #expect(capture.submit() == .saveFailed)
        let old = try #require(store.items.first)

        // The user clears the box, then the disk recovers and something saves.
        capture.setText("")
        itemStorage.failSaves = false
        store.retrySave()
        #expect(itemStorage.saved?.items.map(\.title) == ["old item"])

        // A new, unrelated capture must be a new item.
        capture.open()
        capture.setText("new item")
        let outcome = capture.submit()

        guard case .saved(let new) = outcome else {
            Issue.record("expected saved, got \(outcome)")
            return
        }
        #expect(new.id != old.id)
        #expect(store.items.count == 2)
        #expect(store.item(id: old.id)?.title == "old item")
        #expect(store.item(id: old.id)?.priority == .alert)
        #expect(itemStorage.saved?.items.map(\.title) == ["old item", "new item"])
    }

    @Test func aWhitespaceOnlyBoxAlsoLetsGoOfASavedItem() throws {
        let (capture, store) = try makeCapture()
        capture.setText("old item")
        itemStorage.failSaves = true
        capture.submit()
        capture.setText("  \n ")
        itemStorage.failSaves = false
        store.retrySave()

        capture.setText("new item")
        capture.submit()

        #expect(store.items.map(\.title) == ["old item", "new item"])
    }

    @Test func aNeverSavedItemIsStillRewrittenNotDuplicated() throws {
        let (capture, store) = try makeCapture()
        capture.setText("first wording")
        itemStorage.failSaves = true
        capture.submit()
        capture.setText("")                  // cleared, but the disk is still failing
        capture.setText("second wording")
        itemStorage.failSaves = false
        capture.submit()

        #expect(store.items.map(\.title) == ["second wording"])
    }

    @Test func aStillFailingSaveDoesNotClearTheDraft() throws {
        let (capture, store) = try makeCapture()
        capture.setText("keep me")
        itemStorage.failSaves = true
        capture.submit()
        store.retrySave()
        #expect(capture.draft.text == "keep me")
        #expect(draftStorage.saved?.text == "keep me")
    }

    @Test func atLaunchADraftWhoseItemIsOnDiskIsCleared() throws {
        let item = PsstItem(title: "already saved", createdAt: Date())
        let storage = InMemoryItemStorage(ItemDocument(items: [item]))
        let drafts = InMemoryDraftStorage(StoredDraft(text: "already saved", priority: .alert, pendingItemID: item.id))
        let store = try ItemStore(storage: storage)

        let capture = QuickCapture(store: store, draftStorage: drafts)

        #expect(!capture.hasDraft)
        #expect(capture.draft.text == "")
        #expect(drafts.saved == nil)
    }

    @Test func atLaunchADraftThatDiffersFromItsSavedItemIsKeptWithoutTheLink() throws {
        let item = PsstItem(title: "buy stamps", createdAt: Date())
        let storage = InMemoryItemStorage(ItemDocument(items: [item]))
        let drafts = InMemoryDraftStorage(StoredDraft(text: "buy stamps and envelopes", priority: .alert, pendingItemID: item.id))
        let store = try ItemStore(storage: storage)

        let capture = QuickCapture(store: store, draftStorage: drafts)

        #expect(capture.draft.text == "buy stamps and envelopes")
        #expect(capture.draft.priority == .alert)
        #expect(drafts.saved == StoredDraft(text: "buy stamps and envelopes", priority: .alert))
    }

    @Test func atLaunchADraftWhoseItemIsNotOnDiskIsKeptAndTheLinkDropped() throws {
        let drafts = InMemoryDraftStorage(StoredDraft(text: "only copy", pendingItemID: UUID()))
        let store = try ItemStore(storage: itemStorage)

        let capture = QuickCapture(store: store, draftStorage: drafts)

        #expect(capture.draft.text == "only copy")
        #expect(drafts.saved == StoredDraft(text: "only copy"))
        // Return saves it as a new item, exactly once.
        guard case .saved = capture.submit() else {
            Issue.record("expected saved")
            return
        }
        #expect(store.items.map(\.title) == ["only copy"])
    }

    // MARK: - File storage

    func makeFolder() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("psst-draft-\(UUID().uuidString)")
    }

    func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    @Test func fileDraftStorageRoundTripsEverythingAndForgets() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = FileDraftStorage(fileURL: folder.appendingPathComponent("capture-draft.json"))
        let draft = StoredDraft(text: "  line one\nline two  ", priority: .urgent, pendingItemID: UUID())

        #expect(storage.load() == .none)
        try storage.save(draft)
        #expect(storage.load() == .loaded(draft))
        try storage.save(nil)
        #expect(storage.load() == .none)
        try storage.save(nil)
    }

    @Test func aLegacyPlainTextDraftIsReadAsTextWithNormalPriorityAndReplaced() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacy = folder.appendingPathComponent("capture-draft.txt")
        let json = folder.appendingPathComponent("capture-draft.json")
        try Data("  old plain draft\n".utf8).write(to: legacy)
        let storage = FileDraftStorage(fileURL: json, legacyFileURL: legacy)

        #expect(storage.load() == .loaded(StoredDraft(text: "  old plain draft\n", priority: .normal, pendingItemID: nil)))

        // The first save writes JSON and retires the plain-text file.
        try storage.save(StoredDraft(text: "  old plain draft\n!", priority: .alert))
        #expect(names(in: folder) == ["capture-draft.json"])
        #expect(storage.load() == .loaded(StoredDraft(text: "  old plain draft\n!", priority: .alert)))
    }

    @Test func clearingAlsoRemovesALegacyDraft() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacy = folder.appendingPathComponent("capture-draft.txt")
        try Data("old".utf8).write(to: legacy)
        let storage = FileDraftStorage(fileURL: folder.appendingPathComponent("capture-draft.json"), legacyFileURL: legacy)

        try storage.save(nil)
        #expect(names(in: folder).isEmpty)
        #expect(storage.load() == .none)
    }

    @Test func anUnreadableDraftIsRenamedAsideNotOverwritten() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = folder.appendingPathComponent("capture-draft.json")
        let garbage = Data([0xFF, 0xFE, 0x00, 0x41])
        try garbage.write(to: json)
        let storage = FileDraftStorage(fileURL: json)

        guard case .unreadable(let preserved?) = storage.load() else {
            Issue.record("expected an unreadable draft that was preserved")
            return
        }
        #expect(try Data(contentsOf: preserved) == garbage)
        #expect(preserved.lastPathComponent.hasPrefix("capture-draft.unreadable-"))
        #expect(preserved.pathExtension == "json")
        #expect(!FileManager.default.fileExists(atPath: json.path))

        // New drafts go to a fresh file; the preserved one is untouched.
        try storage.save(StoredDraft(text: "new"))
        #expect(try Data(contentsOf: preserved) == garbage)
        #expect(storage.load() == .loaded(StoredDraft(text: "new")))
    }

    @Test func savingOverAnUnreadableDraftNeverDestroysIt() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = folder.appendingPathComponent("capture-draft.json")
        let bytes = Data("not json at all".utf8)
        try bytes.write(to: json)
        let storage = FileDraftStorage(fileURL: json)

        // Straight to a save, without a load first (for instance clearing a draft).
        try storage.save(nil)

        let aside = names(in: folder).filter { $0.contains("unreadable") }
        #expect(aside.count == 1)
        #expect(try Data(contentsOf: folder.appendingPathComponent(aside[0])) == bytes)
    }

    @Test func aDraftWithAnUnknownPriorityCountsAsUnreadable() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = folder.appendingPathComponent("capture-draft.json")
        try Data(#"{"text":"hi","priority":"critical"}"#.utf8).write(to: json)

        guard case .unreadable(let preserved?) = FileDraftStorage(fileURL: json).load() else {
            Issue.record("expected unreadable")
            return
        }
        #expect(FileManager.default.fileExists(atPath: preserved.path))
    }

    @Test func anUnreadableLegacyDraftIsAlsoSetAside() throws {
        let folder = makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let legacy = folder.appendingPathComponent("capture-draft.txt")
        let bytes = Data([0xFF, 0xFE, 0xFD])
        try bytes.write(to: legacy)
        let storage = FileDraftStorage(fileURL: folder.appendingPathComponent("capture-draft.json"), legacyFileURL: legacy)

        guard case .unreadable(let preserved?) = storage.load() else {
            Issue.record("expected unreadable")
            return
        }
        #expect(try Data(contentsOf: preserved) == bytes)
        #expect(preserved.pathExtension == "txt")
    }
}

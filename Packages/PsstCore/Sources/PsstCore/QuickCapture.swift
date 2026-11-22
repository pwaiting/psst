import Foundation
import Observation

/// What is in the quick capture box.
public struct CaptureDraft: Equatable, Sendable {
    /// Exactly as typed. Never trimmed.
    public var text: String
    public var priority: Priority

    public init(text: String = "", priority: Priority = .normal) {
        self.text = text
        self.priority = priority
    }

    /// Blank or whitespace-only text isn't a capture.
    public var isCapturable: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// True only for non-blank text. Drives "Quick Capture (draft saved)".
    public var hasDraft: Bool { isCapturable }
}

/// Keeps the text of an unsent capture, so that Esc, a crash or a quit doesn't
/// lose it. Only the text is kept; the priority resets to Normal each time the
/// box opens.
public protocol DraftStorage: Sendable {
    /// The kept text, or nil if there is none or it can't be read.
    func load() -> String?
    /// Keeps `text`, or forgets the draft if `text` is nil.
    func save(_ text: String?) throws
}

/// Keeps the draft in a small file, written atomically.
public struct FileDraftStorage: DraftStorage {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `~/Library/Application Support/<folderName>/capture-draft.txt`
    public static func defaultFileURL(folderName: String = "Psst") throws -> URL {
        try FileItemStorage.defaultFileURL(folderName: folderName)
            .deletingLastPathComponent()
            .appendingPathComponent("capture-draft.txt")
    }

    public func load() -> String? {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    public func save(_ text: String?) throws {
        guard let text else {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            return
        }
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(text.utf8).write(to: fileURL, options: .atomic)
    }
}

/// Keeps the draft in memory. For tests and previews.
public final class InMemoryDraftStorage: DraftStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    public var failSaves = false

    public init(_ text: String? = nil) {
        self.stored = text
    }

    public var saved: String? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    public func load() -> String? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    public func save(_ text: String?) throws {
        lock.lock(); defer { lock.unlock() }
        if failSaves { throw CocoaError(.fileWriteUnknown) }
        stored = text
    }
}

/// How an attempt to save the capture ended.
public enum CaptureOutcome: Equatable, Sendable {
    /// The item is on disk and the draft is cleared.
    case saved(PsstItem)
    /// The text was blank. Nothing was saved and nothing was changed.
    case nothingToSave
    /// The item couldn't be written to disk. The text stays as a draft, and
    /// trying again won't add the item twice.
    case saveFailed
}

/// The state behind the quick capture box.
///
/// The text is written to the draft file on every change, and is forgotten only
/// once the item has really been saved to disk (principle #1: never lose a
/// captured thought).
@MainActor
@Observable
public final class QuickCapture {
    public private(set) var draft: CaptureDraft
    /// Set when the draft couldn't be written to disk. The text in memory is
    /// still intact; the next change tries again.
    public private(set) var lastDraftError: Error?

    @ObservationIgnored private let store: ItemStore
    @ObservationIgnored private let draftStorage: DraftStorage
    /// An item that was added in memory but couldn't be saved to disk yet.
    @ObservationIgnored private var unsavedItemID: PsstItem.ID?

    public init(store: ItemStore, draftStorage: DraftStorage) {
        self.store = store
        self.draftStorage = draftStorage
        self.draft = CaptureDraft(text: draftStorage.load() ?? "")
    }

    /// True while there is a kept, non-blank draft.
    public var hasDraft: Bool { draft.hasDraft }

    /// The box is being shown. A kept draft comes back; the priority starts at
    /// Normal again.
    public func open() {
        draft.priority = .normal
    }

    public func setText(_ text: String) {
        guard draft.text != text else { return }
        draft.text = text
        persistDraft()
    }

    public func setPriority(_ priority: Priority) {
        draft.priority = priority
    }

    /// The box is dismissed without saving. Any text stays as a draft.
    public func dismiss() {
        // Already written on every change; this makes sure of it if an earlier
        // write failed.
        if lastDraftError != nil { persistDraft() }
    }

    /// Saves the draft as an item.
    @discardableResult
    public func submit() -> CaptureOutcome {
        guard draft.isCapturable else { return .nothingToSave }

        let item: PsstItem
        if let pending = unsavedItemID, let existing = store.item(id: pending), existing.isActive {
            // An earlier attempt added the item but the write failed. Make the
            // item match what is in the box now, and write again.
            store.rename(pending, to: draft.text)
            store.setPriority(pending, to: draft.priority)
            store.retrySave()
            item = store.item(id: pending) ?? existing
        } else {
            unsavedItemID = nil
            guard let added = store.add(title: draft.text, priority: draft.priority) else {
                return .nothingToSave
            }
            item = added
        }

        // Clear the draft only if the item really reached the disk.
        guard store.lastSaveError == nil else {
            unsavedItemID = item.id
            return .saveFailed
        }
        unsavedItemID = nil
        draft.text = ""
        persistDraft()
        return .saved(item)
    }

    private func persistDraft() {
        do {
            try draftStorage.save(draft.isCapturable ? draft.text : nil)
            lastDraftError = nil
        } catch {
            lastDraftError = error
        }
    }
}

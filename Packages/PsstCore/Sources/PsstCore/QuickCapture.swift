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

/// What is kept on disk for an unsent capture.
public struct StoredDraft: Codable, Equatable, Sendable {
    public var text: String
    public var priority: Priority
    /// An item that was added in memory from this draft but hadn't reached disk
    /// when the draft was last written. Lets a later launch tell "this draft
    /// was in fact saved after all" from "this draft is all that is left".
    public var pendingItemID: UUID?

    public init(text: String, priority: Priority = .normal, pendingItemID: UUID? = nil) {
        self.text = text
        self.priority = priority
        self.pendingItemID = pendingItemID
    }
}

/// What happened when the kept draft was read.
public enum DraftLoadOutcome: Equatable, Sendable {
    /// No draft is kept.
    case none
    case loaded(StoredDraft)
    /// The draft file couldn't be read. It was renamed aside to `preservedAt`
    /// (nil if even that failed, in which case it is left untouched and no
    /// later save will overwrite it) and the box starts empty.
    case unreadable(preservedAt: URL?)
}

/// Keeps an unsent capture, so that Esc, a crash or a quit doesn't lose it.
public protocol DraftStorage: Sendable {
    func load() -> DraftLoadOutcome
    /// Keeps `draft`, or forgets the draft if it is nil.
    func save(_ draft: StoredDraft?) throws
}

/// Keeps the draft in a small JSON file, written atomically.
///
/// Like `FileItemStorage`, it never overwrites or deletes a file it can't read:
/// that file is renamed aside first, and if that fails the save is refused.
///
/// A draft written by the first version of quick capture was plain text, in
/// `capture-draft.txt`. If `legacyFileURL` is given and holds such a file, it is
/// read as text with Normal priority, and removed once a JSON draft replaces it.
public struct FileDraftStorage: DraftStorage {
    public let fileURL: URL
    public let legacyFileURL: URL?

    public init(fileURL: URL, legacyFileURL: URL? = nil) {
        self.fileURL = fileURL
        self.legacyFileURL = legacyFileURL
    }

    /// `~/Library/Application Support/<folderName>/capture-draft.json`
    public static func defaultFileURL(folderName: String = "Psst") throws -> URL {
        try FileItemStorage.defaultFileURL(folderName: folderName)
            .deletingLastPathComponent()
            .appendingPathComponent("capture-draft.json")
    }

    /// `~/Library/Application Support/<folderName>/capture-draft.txt`
    public static func defaultLegacyFileURL(folderName: String = "Psst") throws -> URL {
        try FileItemStorage.defaultFileURL(folderName: folderName)
            .deletingLastPathComponent()
            .appendingPathComponent("capture-draft.txt")
    }

    public func load() -> DraftLoadOutcome {
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            if let draft = Self.readJSON(fileURL) { return .loaded(draft) }
            return .unreadable(preservedAt: try? moveAside(fileURL))
        }
        if let legacy = legacyFileURL, fm.fileExists(atPath: legacy.path) {
            if let text = Self.readText(legacy) {
                return text.isEmpty ? .none : .loaded(StoredDraft(text: text))
            }
            return .unreadable(preservedAt: try? moveAside(legacy))
        }
        return .none
    }

    public func save(_ draft: StoredDraft?) throws {
        let fm = FileManager.default
        // Never write over, or delete, something we couldn't read.
        if fm.fileExists(atPath: fileURL.path), Self.readJSON(fileURL) == nil {
            _ = try moveAside(fileURL)
        }
        if let legacy = legacyFileURL, fm.fileExists(atPath: legacy.path), Self.readText(legacy) == nil {
            _ = try moveAside(legacy)
        }

        guard let draft else {
            try removeIfPresent(fileURL)
            if let legacy = legacyFileURL { try removeIfPresent(legacy) }
            return
        }
        try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(draft).write(to: fileURL, options: .atomic)
        // The JSON draft now supersedes any plain-text one. Best effort: if it
        // stays, the JSON file is read first anyway.
        if let legacy = legacyFileURL { try? removeIfPresent(legacy) }
    }

    // MARK: - Helpers

    private static func readJSON(_ url: URL) -> StoredDraft? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(StoredDraft.self, from: data)
    }

    private static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func removeIfPresent(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Same pattern as `FileItemStorage`: `<name>.unreadable-<timestamp>.<ext>`.
    private func moveAside(_ url: URL) throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let name = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let folder = url.deletingLastPathComponent()
        func candidate(_ suffix: String) -> URL {
            folder.appendingPathComponent("\(name).unreadable-\(stamp)\(suffix)").appendingPathExtension(ext)
        }
        var target = candidate("")
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = candidate("-\(n)")
            n += 1
        }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}

/// Keeps the draft in memory. For tests and previews.
public final class InMemoryDraftStorage: DraftStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: StoredDraft?
    public var failSaves = false

    public init(_ draft: StoredDraft? = nil) {
        self.stored = draft
    }

    public var saved: StoredDraft? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    public func load() -> DraftLoadOutcome {
        lock.lock(); defer { lock.unlock() }
        return stored.map { .loaded($0) } ?? .none
    }

    public func save(_ draft: StoredDraft?) throws {
        lock.lock(); defer { lock.unlock() }
        if failSaves { throw CocoaError(.fileWriteUnknown) }
        stored = draft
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
/// The draft (text, priority, and a link to any item already added from it) is
/// written on every change, and is forgotten only once the item has really been
/// saved to disk (principle #1: never lose a captured thought).
@MainActor
@Observable
public final class QuickCapture {
    public private(set) var draft: CaptureDraft
    /// Set when the draft couldn't be written to disk. The text in memory is
    /// still intact; the next change tries again.
    public private(set) var lastDraftError: Error?
    /// How reading the kept draft went at launch, so the app can report an
    /// unreadable draft file.
    public let draftLoadOutcome: DraftLoadOutcome

    /// Whether dates in the text are read ("tomorrow at 2pm"). The box's "Keep
    /// as typed" turns it off for this capture; it is on again for the next.
    public var readsDates = true
    /// Items saved since the box was opened (Shift-Return keeps it open for the
    /// next one), for the box's "Saved 3" line.
    public private(set) var savedSinceOpen = 0

    @ObservationIgnored private let store: ItemStore
    @ObservationIgnored private let draftStorage: DraftStorage
    @ObservationIgnored private let calendar: Calendar
    /// An item that was added from this draft but hadn't reached disk when its
    /// save was attempted. Kept in the draft file too.
    @ObservationIgnored private var pendingItemID: PsstItem.ID?

    public init(store: ItemStore, draftStorage: DraftStorage, calendar: Calendar = .current) {
        self.store = store
        self.draftStorage = draftStorage
        self.calendar = calendar

        let outcome = draftStorage.load()
        draftLoadOutcome = outcome
        if case .loaded(let stored) = outcome {
            draft = CaptureDraft(text: stored.text, priority: stored.priority)
            pendingItemID = stored.pendingItemID
        } else {
            draft = CaptureDraft()
        }

        store.observeSaves { [weak self] document in
            self?.reconcile(savedItems: document.items)
        }

        // At launch the store holds exactly what was on disk. A pending item
        // that isn't there can never be saved now (it only ever lived in the
        // memory of a session that ended), so the link is dropped and the draft
        // stays as the only copy.
        if let pending = pendingItemID, store.item(id: pending) == nil {
            pendingItemID = nil
            persistDraft()
        }
        reconcile(savedItems: store.items)
    }

    /// True while there is a kept, non-blank draft.
    public var hasDraft: Bool { draft.hasDraft }

    /// The date read from the text, if any (and if reading dates is on).
    public var parsed: ParsedCapture? {
        guard readsDates else { return nil }
        return NaturalDate.parse(draft.text, now: store.currentDate(), calendar: calendar)
    }

    /// The priority the item will get. A Normal item never nudges, so giving it
    /// a due time makes it an Alert: otherwise the time would do nothing.
    public var effectivePriority: Priority {
        parsed != nil && draft.priority == .normal ? .alert : draft.priority
    }

    /// The title the item will get: the text without the date phrase.
    public var effectiveTitle: String {
        parsed?.title ?? draft.text
    }

    /// The box is being shown. A kept draft comes back as it was, priority
    /// included. With no draft the priority starts at Normal.
    public func open() {
        savedSinceOpen = 0
        if !draft.hasDraft { draft.priority = .normal }
    }

    public func setText(_ text: String) {
        guard draft.text != text else { return }
        draft.text = text
        persistDraft()
    }

    public func setPriority(_ priority: Priority) {
        guard draft.priority != priority else { return }
        draft.priority = priority
        persistDraft()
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
        // Read these first: a successful save below can clear the draft.
        let parse = parsed
        let text = parse?.title ?? draft.text
        let priority = effectivePriority
        let dueAt = parse?.dueAt

        let item: PsstItem
        if let pending = pendingItemID, let existing = store.item(id: pending), existing.isActive {
            // An earlier attempt added the item but the write failed. Make the
            // item match what is in the box now, and write again.
            store.rename(pending, to: text)
            store.setPriority(pending, to: priority)
            if existing.dueAt != dueAt { store.setDue(pending, to: dueAt) }
            if existing.repeatRule != parse?.repeatRule { store.setRepeat(pending, to: parse?.repeatRule) }
            store.retrySave()
            item = store.item(id: pending) ?? existing
        } else {
            pendingItemID = nil
            guard let added = store.add(title: text, priority: priority, dueAt: dueAt, repeatRule: parse?.repeatRule) else {
                return .nothingToSave
            }
            item = added
        }

        // Clear the draft only if the item really reached the disk.
        guard store.lastSaveError == nil else {
            pendingItemID = item.id
            persistDraft()
            return .saveFailed
        }
        clearDraft()
        savedSinceOpen += 1
        return .saved(item)
    }

    // MARK: - Internals

    /// Called after every successful save of the items, and at launch. If the
    /// item this draft produced is now on disk, the draft has done its job:
    /// clear it, unless the user has typed something different since (that text
    /// isn't on disk, so it stays, without the link).
    private func reconcile(savedItems: [PsstItem]) {
        guard let pending = pendingItemID,
              let saved = savedItems.first(where: { $0.id == pending }) else { return }
        if draft.text == saved.title || effectiveTitle == saved.title {
            clearDraft()
        } else {
            // Whatever the draft holds now (different text, or nothing at all),
            // the item is safe on disk, so the link always goes. Rewriting an
            // item on Return is only for one that has never been saved; without
            // this, a later unrelated capture would overwrite a saved item.
            pendingItemID = nil
            persistDraft()
        }
    }

    private func clearDraft() {
        readsDates = true
        draft = CaptureDraft()
        pendingItemID = nil
        persistDraft()
    }

    private func persistDraft() {
        let stored = draft.isCapturable
            ? StoredDraft(text: draft.text, priority: draft.priority, pendingItemID: pendingItemID)
            : nil
        do {
            try draftStorage.save(stored)
            lastDraftError = nil
        } catch {
            lastDraftError = error
        }
    }
}

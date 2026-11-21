import Foundation

/// Everything Psst saves, in one file.
public struct ItemDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var items: [PsstItem]
    /// The start of the day on which the morning carryover was last completed.
    public var lastCarryoverDay: Date?

    public init(
        version: Int = ItemDocument.currentVersion,
        items: [PsstItem] = [],
        lastCarryoverDay: Date? = nil
    ) {
        self.version = version
        self.items = items
        self.lastCarryoverDay = lastCarryoverDay
    }
}

/// What happened when the store was opened.
public enum LoadOutcome: Equatable, Sendable {
    /// No data file existed yet, so this is a fresh start.
    case fresh
    /// The data file loaded normally.
    case loaded
    /// The data file was unreadable. It was preserved at `preservedAt`, and the
    /// backup was used instead.
    case recoveredFromBackup(preservedAt: URL)
    /// The data file and the backup were both unreadable. The data file was
    /// preserved at `preservedAt` and the store started empty.
    case startedEmpty(preservedAt: URL)
}

public protocol ItemStorage: Sendable {
    func load() throws -> (document: ItemDocument, outcome: LoadOutcome)
    func save(_ document: ItemDocument) throws
}

/// Stores the document as JSON in a single file.
///
/// Safety properties, in service of "never lose a captured thought":
/// - Writes are atomic: data goes to a temporary file that is then swapped in,
///   so a crash mid-write leaves the previous file intact.
/// - After a successful load, the file is copied to `<name>.bak`.
/// - A file that can't be decoded (corrupt, or written by a newer version) is
///   never overwritten or deleted. It is renamed aside, and the backup is tried.
public struct FileItemStorage: ItemStorage {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// `~/Library/Application Support/<folderName>/items.json`
    public static func defaultFileURL(folderName: String = "Psst") throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent("items.json")
    }

    var backupURL: URL { fileURL.appendingPathExtension("bak") }

    public func load() throws -> (document: ItemDocument, outcome: LoadOutcome) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else {
            return (ItemDocument(), .fresh)
        }

        if let document = try? Self.read(fileURL) {
            // Best effort: a failed backup must not stop the app from opening.
            _ = try? replace(backupURL, withCopyOf: fileURL)
            return (document, .loaded)
        }

        // Unreadable. Preserve it before anything can overwrite it.
        let preserved = try moveAside(fileURL)

        if let document = try? Self.read(backupURL) {
            try save(document)
            return (document, .recoveredFromBackup(preservedAt: preserved))
        }
        return (ItemDocument(), .startedEmpty(preservedAt: preserved))
    }

    public func save(_ document: ItemDocument) throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try Self.encoder.encode(document)
        try data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Helpers

    private static func read(_ url: URL) throws -> ItemDocument {
        let data = try Data(contentsOf: url)
        let document = try decoder.decode(ItemDocument.self, from: data)
        // A newer file format may carry data we would silently drop on save.
        guard document.version <= ItemDocument.currentVersion else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return document
    }

    private func moveAside(_ url: URL) throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let name = url.deletingPathExtension().lastPathComponent
        var target = url.deletingLastPathComponent()
            .appendingPathComponent("\(name).unreadable-\(stamp).json")
        var suffix = 2
        while FileManager.default.fileExists(atPath: target.path) {
            target = url.deletingLastPathComponent()
                .appendingPathComponent("\(name).unreadable-\(stamp)-\(suffix).json")
            suffix += 1
        }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    private func replace(_ destination: URL, withCopyOf source: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: source, to: destination)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

/// Keeps the document in memory. For tests and previews.
public final class InMemoryItemStorage: ItemStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: ItemDocument?
    public var failSaves = false

    public init(_ document: ItemDocument? = nil) {
        self.stored = document
    }

    public var saved: ItemDocument? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    public func load() throws -> (document: ItemDocument, outcome: LoadOutcome) {
        lock.lock(); defer { lock.unlock() }
        if let stored { return (stored, .loaded) }
        return (ItemDocument(), .fresh)
    }

    public func save(_ document: ItemDocument) throws {
        lock.lock(); defer { lock.unlock() }
        if failSaves { throw CocoaError(.fileWriteUnknown) }
        stored = document
    }
}

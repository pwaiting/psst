import Foundation
import Testing
@testable import PsstCore

@Suite final class PersistenceTests {
    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("items.json") }
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PsstCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    func sampleDocument() -> ItemDocument {
        var item = PsstItem(title: "Call the dentist", priority: .urgent, createdAt: t0)
        item.snoozedUntil = t0.addingTimeInterval(3600)
        return ItemDocument(items: [item], lastCarryoverDay: t0)
    }

    @Test func freshStart() throws {
        let result = try FileItemStorage(fileURL: fileURL).load()
        #expect(result.outcome == .fresh)
        #expect(result.document.items.isEmpty)
    }

    @Test func roundTrip() throws {
        let storage = FileItemStorage(fileURL: fileURL)
        let document = sampleDocument()
        try storage.save(document)

        let result = try storage.load()
        #expect(result.outcome == .loaded)
        #expect(result.document == document)
    }

    @Test func saveCreatesMissingDirectory() throws {
        let nested = directory.appendingPathComponent("a/b/items.json")
        try FileItemStorage(fileURL: nested).save(sampleDocument())
        #expect(FileManager.default.fileExists(atPath: nested.path))
    }

    @Test func successfulLoadWritesBackup() throws {
        let storage = FileItemStorage(fileURL: fileURL)
        try storage.save(sampleDocument())
        _ = try storage.load()
        #expect(FileManager.default.fileExists(atPath: storage.backupURL.path))
    }

    @Test func corruptFileIsPreservedAndBackupIsUsed() throws {
        let storage = FileItemStorage(fileURL: fileURL)
        let document = sampleDocument()
        try storage.save(document)
        _ = try storage.load()  // creates the backup

        try Data("{ this is not json".utf8).write(to: fileURL)

        let result = try storage.load()
        guard case .recoveredFromBackup(let preserved) = result.outcome else {
            Issue.record("expected recovery, got \(result.outcome)")
            return
        }
        #expect(result.document == document)
        #expect(try String(contentsOf: preserved, encoding: .utf8) == "{ this is not json")
        // The recovered data is back in the main file.
        #expect(try storage.load().document == document)
    }

    @Test func corruptFileWithNoBackupIsPreservedNotOverwritten() throws {
        try Data("garbage".utf8).write(to: fileURL)

        let result = try FileItemStorage(fileURL: fileURL).load()
        guard case .startedEmpty(let preserved) = result.outcome else {
            Issue.record("expected startedEmpty, got \(result.outcome)")
            return
        }
        #expect(result.document.items.isEmpty)
        #expect(try String(contentsOf: preserved, encoding: .utf8) == "garbage")
    }

    @Test func fileFromNewerVersionIsPreservedNotDropped() throws {
        var future = sampleDocument()
        future.version = ItemDocument.currentVersion + 1
        let storage = FileItemStorage(fileURL: fileURL)
        try storage.save(future)
        let original = try Data(contentsOf: fileURL)

        let result = try storage.load()
        guard case .startedEmpty(let preserved) = result.outcome else {
            Issue.record("expected startedEmpty, got \(result.outcome)")
            return
        }
        #expect(try Data(contentsOf: preserved) == original)
    }

    @Test func repeatedUnreadableFilesNeverCollide() throws {
        let storage = FileItemStorage(fileURL: fileURL)
        var preserved: Set<URL> = []
        for i in 0..<3 {
            try Data("garbage \(i)".utf8).write(to: fileURL)
            if case .startedEmpty(let url) = try storage.load().outcome {
                preserved.insert(url)
            }
        }
        #expect(preserved.count == 3)
    }
}

import Foundation
import Observation

/// How the panel shows the time left until the next nudge. Off by default.
public enum CountdownStyle: String, Codable, CaseIterable, Sendable {
    case off, bar, ring, dots, numeric

    public var label: String {
        switch self {
        case .off: "Off"
        case .bar: "Bar"
        case .ring: "Ring"
        case .dots: "Dots"
        case .numeric: "Minutes"
        }
    }
}

/// A daily quiet period, as minutes after midnight. It may run past midnight
/// (22:00 to 07:00). During it Alerts wait and arrive once it ends; Urgents
/// still come, but silently and uncounted.
public struct QuietHours: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var startMinute: Int
    public var endMinute: Int

    public init(enabled: Bool = false, startMinute: Int = 22 * 60, endMinute: Int = 7 * 60) {
        self.enabled = enabled
        self.startMinute = startMinute
        self.endMinute = endMinute
    }

    public func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled, startMinute != endMinute else { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if startMinute < endMinute {
            return minute >= startMinute && minute < endMinute
        }
        return minute >= startMinute || minute < endMinute
    }
}

/// Everything in Settings. Every field decodes optionally, so a settings file
/// from an older (or newer) Psst always opens; values out of range are pulled
/// back into range (`normalized`).
public struct AppSettings: Codable, Equatable, Sendable {
    public var alertIntervalMinutes: Int
    public var urgentIntervalMinutes: Int
    public var alertSound: String
    public var urgentSound: String
    public var escalatedSound: String
    public var quietHours: QuietHours
    public var hideNotificationText: Bool
    public var countdownStyle: CountdownStyle
    /// Rows shown under "Up next" before "N more". 0 means all.
    public var upNextLimit: Int
    /// A small sound and animation on Done. No points, no streaks.
    public var celebration: Bool
    /// Length of a Start block (M10).
    public var focusMinutes: Int
    /// Bring in items from the Apple Reminders list "Psst" (M11). Off until the
    /// user turns it on (it needs the Reminders permission).
    public var remindersInbox: Bool
    /// Calendar-aware hold (M12): during a busy calendar event, treat nudges
    /// like quiet hours and hide banner text. Off until turned on (it needs the
    /// Calendars permission).
    public var calendarHold: Bool

    public static let focusMinutesRange = 5...120

    public static let alertIntervalRange = 1...240
    public static let urgentIntervalRange = 1...120
    public static let upNextChoices = [3, 5, 10, 0]
    /// macOS system sounds offered in Settings.
    public static let soundChoices = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse",
        "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink",
    ]

    public init(
        alertIntervalMinutes: Int = 30,
        urgentIntervalMinutes: Int = 10,
        alertSound: String = "Glass",
        urgentSound: String = "Funk",
        escalatedSound: String = "Sosumi",
        quietHours: QuietHours = QuietHours(),
        hideNotificationText: Bool = false,
        countdownStyle: CountdownStyle = .off,
        upNextLimit: Int = 3,
        celebration: Bool = true,
        focusMinutes: Int = 25,
        remindersInbox: Bool = false,
        calendarHold: Bool = false
    ) {
        self.alertIntervalMinutes = alertIntervalMinutes
        self.urgentIntervalMinutes = urgentIntervalMinutes
        self.alertSound = alertSound
        self.urgentSound = urgentSound
        self.escalatedSound = escalatedSound
        self.quietHours = quietHours
        self.hideNotificationText = hideNotificationText
        self.countdownStyle = countdownStyle
        self.upNextLimit = upNextLimit
        self.celebration = celebration
        self.focusMinutes = focusMinutes
        self.remindersInbox = remindersInbox
        self.calendarHold = calendarHold
    }

    public init(from decoder: Decoder) throws {
        let d = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        alertIntervalMinutes = value(.alertIntervalMinutes, d.alertIntervalMinutes)
        urgentIntervalMinutes = value(.urgentIntervalMinutes, d.urgentIntervalMinutes)
        alertSound = value(.alertSound, d.alertSound)
        urgentSound = value(.urgentSound, d.urgentSound)
        escalatedSound = value(.escalatedSound, d.escalatedSound)
        quietHours = value(.quietHours, d.quietHours)
        hideNotificationText = value(.hideNotificationText, d.hideNotificationText)
        countdownStyle = value(.countdownStyle, d.countdownStyle)
        upNextLimit = value(.upNextLimit, d.upNextLimit)
        celebration = value(.celebration, d.celebration)
        focusMinutes = value(.focusMinutes, d.focusMinutes)
        remindersInbox = value(.remindersInbox, d.remindersInbox)
        calendarHold = value(.calendarHold, d.calendarHold)
        self = normalized()
    }

    /// Pulls every value into its allowed range.
    public func normalized() -> AppSettings {
        var s = self
        s.alertIntervalMinutes = min(max(s.alertIntervalMinutes, Self.alertIntervalRange.lowerBound), Self.alertIntervalRange.upperBound)
        s.urgentIntervalMinutes = min(max(s.urgentIntervalMinutes, Self.urgentIntervalRange.lowerBound), Self.urgentIntervalRange.upperBound)
        s.upNextLimit = max(s.upNextLimit, 0)
        s.focusMinutes = min(max(s.focusMinutes, Self.focusMinutesRange.lowerBound), Self.focusMinutesRange.upperBound)
        s.quietHours.startMinute = min(max(s.quietHours.startMinute, 0), 24 * 60 - 1)
        s.quietHours.endMinute = min(max(s.quietHours.endMinute, 0), 24 * 60 - 1)
        let fallback = AppSettings()
        if !Self.soundChoices.contains(s.alertSound) { s.alertSound = fallback.alertSound }
        if !Self.soundChoices.contains(s.urgentSound) { s.urgentSound = fallback.urgentSound }
        if !Self.soundChoices.contains(s.escalatedSound) { s.escalatedSound = fallback.escalatedSound }
        return s
    }

    /// The nudge timings these settings ask for, on top of `base` (which keeps
    /// everything Settings doesn't cover).
    public func nudgeSettings(base: NudgeSettings = NudgeSettings()) -> NudgeSettings {
        var n = base
        n.alertInterval = TimeInterval(alertIntervalMinutes * 60)
        n.urgentInterval = TimeInterval(urgentIntervalMinutes * 60)
        return n
    }

    /// The system sound name for a cue.
    public func soundName(for cue: SoundCue) -> String {
        switch cue {
        case .alert: alertSound
        case .urgent: urgentSound
        case .urgentEscalated: escalatedSound
        }
    }
}

/// Where settings are kept.
public protocol SettingsStorage: Sendable {
    func load() -> (settings: AppSettings, preservedAt: URL?)
    func save(_ settings: AppSettings) throws
}

/// `settings.json` beside `items.json`. Written atomically. An unreadable file
/// is renamed aside (never overwritten) and the defaults are used.
public struct FileSettingsStorage: SettingsStorage {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    public static func defaultFileURL(folderName: String = "Psst") throws -> URL {
        try FileItemStorage.defaultFileURL(folderName: folderName)
            .deletingLastPathComponent()
            .appendingPathComponent("settings.json")
    }

    public func load() -> (settings: AppSettings, preservedAt: URL?) {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return (AppSettings(), nil) }
        if let data = try? Data(contentsOf: fileURL),
           let settings = try? JSONDecoder().decode(AppSettings.self, from: data) {
            return (settings, nil)
        }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let target = fileURL.deletingLastPathComponent()
            .appendingPathComponent("settings.unreadable-\(stamp)-\(UUID().uuidString.prefix(4)).json")
        let moved = (try? FileManager.default.moveItem(at: fileURL, to: target)) != nil
        return (AppSettings(), moved ? target : nil)
    }

    public func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: fileURL, options: .atomic)
    }
}

public final class InMemorySettingsStorage: SettingsStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AppSettings?
    public var failSaves = false

    public init(_ settings: AppSettings? = nil) { stored = settings }

    public var saved: AppSettings? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    public func load() -> (settings: AppSettings, preservedAt: URL?) {
        lock.lock(); defer { lock.unlock() }
        return (stored ?? AppSettings(), nil)
    }

    public func save(_ settings: AppSettings) throws {
        lock.lock(); defer { lock.unlock() }
        if failSaves { throw CocoaError(.fileWriteUnknown) }
        stored = settings
    }
}

/// The live settings. Every change is normalized and saved at once; a failed
/// save keeps the change in memory and is retried with the next one.
@MainActor
@Observable
public final class SettingsStore {
    public private(set) var settings: AppSettings
    public private(set) var lastSaveError: Error?
    /// Where an unreadable settings file was moved, if that happened at launch.
    public let preservedUnreadableFile: URL?

    @ObservationIgnored private let storage: SettingsStorage
    @ObservationIgnored private var observers: [@MainActor (AppSettings) -> Void] = []

    public init(storage: SettingsStorage) {
        let loaded = storage.load()
        self.storage = storage
        self.settings = loaded.settings.normalized()
        self.preservedUnreadableFile = loaded.preservedAt
    }

    public func update(_ change: (inout AppSettings) -> Void) {
        var new = settings
        change(&new)
        new = new.normalized()
        guard new != settings else { return }
        settings = new
        do {
            try storage.save(new)
            lastSaveError = nil
        } catch {
            lastSaveError = error
        }
        for observer in observers { observer(new) }
    }

    /// Called after every change (saved or not), for the app to apply it.
    public func observe(_ handler: @escaping @MainActor (AppSettings) -> Void) {
        observers.append(handler)
    }
}

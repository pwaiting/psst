import Foundation

/// Works out why the panel gained or lost key status, for the log. AppKit
/// doesn't say, and some changes arrive after the input that caused them (focus
/// is handed back a moment after Esc), so recent input is remembered briefly.
///
/// This is a best guess by timing, only for diagnostics. Nothing decides focus
/// from it.
public struct PanelKeyAttribution: Sendable {
    public enum Trigger: String, Sendable {
        case click
        case escape = "Esc"
        case nudge
        case other
    }

    public enum Input: Sendable {
        case click
        case escape
    }

    /// How long after a click or Esc a key change is still put down to it. Long
    /// enough for an edit to get the keyboard (it waits up to a second).
    public static let window: TimeInterval = 1.5

    private var lastInput: (input: Input, at: Date)?
    private var nudging = false

    public init() {}

    public mutating func note(_ input: Input, at time: Date) {
        lastInput = (input, time)
    }

    /// Bracket the synchronous work of showing the panel for a nudge. A nudge is
    /// never meant to change key status, so a change in between is its doing.
    public mutating func nudgeBegan() { nudging = true }
    public mutating func nudgeEnded() { nudging = false }

    public func trigger(at time: Date) -> Trigger {
        if nudging { return .nudge }
        guard let lastInput else { return .other }
        let age = time.timeIntervalSince(lastInput.at)
        guard age >= 0, age <= Self.window else { return .other }
        switch lastInput.input {
        case .click: return .click
        case .escape: return .escape
        }
    }
}

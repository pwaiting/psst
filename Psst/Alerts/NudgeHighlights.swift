import Foundation
import Observation
import PsstCore

/// Which items just nudged, so the panel can flash them briefly. Short-lived on
/// purpose: the lasting cues (the "waiting" mark, an escalated Urgent's pulse)
/// come from the item itself, not from here.
@MainActor
@Observable
final class NudgeHighlights {
    /// How long a nudged item stays flashed.
    nonisolated static let flashDuration: TimeInterval = 4

    private(set) var flashing: Set<PsstItem.ID> = []
    @ObservationIgnored private var tokens: [PsstItem.ID: UUID] = [:]

    func flash(_ ids: [PsstItem.ID], for seconds: TimeInterval = NudgeHighlights.flashDuration) {
        for id in ids {
            // A newer nudge for the same item restarts its flash: the older
            // timer sees a different token and leaves it alone.
            let token = UUID()
            tokens[id] = token
            flashing.insert(id)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, self.tokens[id] == token else { return }
                self.tokens[id] = nil
                self.flashing.remove(id)
            }
        }
    }
}

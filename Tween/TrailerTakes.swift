import Foundation

/// Trailer takes: Tween plays a short UI moment by itself (panels, accent colours, the tutorial, Reset, sound
/// looks, the Picture look) so it can be screen-recorded while someone plays, with no mouse in the shot and
/// without bringing any window forward. Started from outside with
/// `defaults write io.github.sjdsjadjajdjsa.tween trailerTake -string accents` (any name in `TrailerTake`).
/// Every setting a take changes is put back when it ends. Each start and end goes in live.log, so the edit can
/// put a cursor and clicks on the right moments. Unused, it does nothing.
enum TrailerTake: String, CaseIterable {
    case panels, accents, tutorial, reset, pill, sound, picture, settings

    static let key = "trailerTake"

    /// The accents in the order the take shows them: every other choice, ending back on the one in use.
    static func accentTour(from current: AccentChoice) -> [AccentChoice] {
        let order: [AccentChoice] = [.water, .sage, .sand, .rose, .graphite]
        let start = order.firstIndex(of: current) ?? 0
        return (1...order.count).map { order[(start + $0) % order.count] } + (order.contains(current) ? [] : [current])
    }
}

extension UserDefaults {
    @objc dynamic var trailerTake: String? { string(forKey: TrailerTake.key) }
}

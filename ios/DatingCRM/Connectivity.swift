import Foundation
import Network

/// Whether the phone has a connection, for the status strip's offline message. One per signed-in app, owned by
/// `MainTabView`. While offline the screens keep what they last showed (`TabCache`, quiet reloads) and the strip says
/// so once, instead of every screen swapping its content for an error. Coming back online bumps `reconnects`, and the
/// tabs reload.
@MainActor @Observable final class Connectivity {
    /// When the connection went, or nil while online. The strip shows it: "Offline · as of 10:12".
    private(set) var offlineSince: Date?
    /// Counts the returns to online in this launch: watch it to reload.
    private(set) var reconnects = 0

    var isOffline: Bool { offlineSince != nil }

    private let monitor = NWPathMonitor()

    /// `monitoring: false` for tests, which call `update` themselves.
    init(monitoring: Bool = true) {
        guard monitoring else { return }
        // Sendable, so not on the main actor: the monitor calls it on its own queue.
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in self?.update(online: online) }
        }
        monitor.start(queue: DispatchQueue(label: "Connectivity", qos: .utility))
    }

    deinit {
        monitor.cancel()
    }

    /// The path monitor's answer. Also called by tests.
    func update(online: Bool, now: Date = .now) {
        if online {
            if offlineSince != nil { reconnects += 1 }
            offlineSince = nil
        } else if offlineSince == nil {
            offlineSince = now
        }
    }

    /// The strip's words while offline: since when what shows is from.
    static func text(since: Date) -> String {
        "Offline · as of \(since.formatted(date: .omitted, time: .shortened))"
    }
}

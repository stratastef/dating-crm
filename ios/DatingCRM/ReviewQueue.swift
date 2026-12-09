import Foundation

/// The review queue as Review shows it. Dismissing a draft takes it out at once, but the server hears of it only
/// once Undo is no longer on offer: Undo puts it back without a call, and a dismissal never reaches the server
/// half undone.
@Observable final class ReviewQueue {
    private(set) var items: [QueueItem] = []
    private(set) var loaded = false
    var error: String?
    /// Counts the times the user's own action took out the last item: Review plays done on each. A load that comes
    /// back empty is not one, since autopilot or another phone cleared it.
    private(set) var cleared = 0
    /// How many items the user's own actions took out of Review today (sent, dismissed, cleared, handled), for the
    /// "All caught up" screen. Kept on the phone across launches, and starts again at 0 each day.
    private(set) var clearedToday = 0

    private let client: APIClient
    private let undoWindow: Duration
    private let defaults: UserDefaults
    /// Drafts dismissed but not yet sent to the server, by item ID, with where they stood.
    private var dismissing: [String: (item: QueueItem, index: Int, commit: Task<Void, Never>)] = [:]

    /// `undoWindow` matches how long the toast offers Undo.
    init(client: APIClient, undoWindow: Duration = .seconds(5), defaults: UserDefaults = .standard) {
        self.client = client
        self.undoWindow = undoWindow
        self.defaults = defaults
        clearedToday = Self.clearedCount(defaults)
    }

    func load() async {
        do {
            items = try await client.queue().filter { dismissing[$0.id] == nil }
            error = nil
            clearedToday = Self.clearedCount(defaults)  // a new day starts again at 0
        } catch {
            if Task.isCancelled { return }  // the screen went away; the next load shows the queue
            if loaded && FriendlyError.isOffline(error) { return }  // offline: the status strip says so, and what shows stays
            self.error = error.friendly
        }
        loaded = true
    }

    /// For an item the server no longer holds: sent, declined, taken over or handed back.
    func remove(_ item: QueueItem) {
        let waiting = !items.isEmpty
        let before = items.count
        items.removeAll { $0.id == item.id }
        if items.count < before { countCleared(1) }
        if waiting && items.isEmpty { cleared += 1 }
    }

    /// Takes a draft out of Review now and dismisses it on the server after `undoWindow`, unless `undo` runs first.
    /// Returns the wait-then-dismiss task.
    @discardableResult
    func dismiss(_ item: QueueItem) -> Task<Void, Never> {
        let index = items.firstIndex { $0.id == item.id } ?? items.count
        remove(item)
        let commit = Task {
            guard (try? await Task.sleep(for: undoWindow)) != nil, let draft = item.draft else { return }
            dismissing[item.id] = nil
            do {
                try await client.dismiss(draftID: draft.id)
            } catch {
                await load()  // it is still pending on the server, so it comes back
                self.error = "The draft for \(item.cardName) was not dismissed: \(error.friendly)"
            }
        }
        dismissing[item.id] = (item, index, commit)
        return commit
    }

    /// Undo of a Send (`Toast.sending`): the server takes the draft back while it still holds it, and the draft
    /// returns as the server has it again, pending and editable.
    func undoSend(_ item: QueueItem) async {
        guard let draft = item.draft else { return }
        do {
            _ = try await client.undoSend(draftID: draft.id)
            countCleared(-1)
            await load()
        } catch let late as APIError where late.status == 409 {
            await load()  // a send that failed meanwhile comes back as a failed send
            error = "Too late to undo the message to \(item.cardName)."
        } catch {
            self.error = error.friendly
        }
    }

    func undo(_ item: QueueItem) {
        guard let dismissed = dismissing.removeValue(forKey: item.id) else { return }
        dismissed.commit.cancel()
        items.insert(dismissed.item, at: min(dismissed.index, items.count))
        countCleared(-1)
    }

    // MARK: Cleared today

    private static let clearedDayKey = "reviewClearedDay"
    private static let clearedCountKey = "reviewClearedCount"

    /// Today's count as stored: 0 when the stored count is from another day.
    static func clearedCount(_ defaults: UserDefaults, now: Date = .now) -> Int {
        defaults.string(forKey: clearedDayKey) == day(now) ? defaults.integer(forKey: clearedCountKey) : 0
    }

    private func countCleared(_ delta: Int, now: Date = .now) {
        clearedToday = max(0, Self.clearedCount(defaults, now: now) + delta)
        defaults.set(Self.day(now), forKey: Self.clearedDayKey)
        defaults.set(clearedToday, forKey: Self.clearedCountKey)
    }

    /// The phone's calendar day, as "2026-12-09".
    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }
}

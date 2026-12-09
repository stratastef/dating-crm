import EventKit
import EventKitUI
import SwiftUI

/// iOS's own new-event sheet, filled in with the plan: Add to Calendar on the Next up card. The sheet runs outside the
/// app, so it needs no calendar permission and the app never reads the user's calendar; the user picks the calendar
/// and saves or cancels there.
struct AddToCalendar: UIViewControllerRepresentable {
    let title: String
    /// The due day; with `time`, the event starts then and lasts two hours, else it is all day.
    let day: Date
    let time: Date?
    let done: () -> Void

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        event.title = title
        if let time {
            event.startDate = time
            event.endDate = time.addingTimeInterval(2 * 3600)
        } else {
            event.isAllDay = true
            event.startDate = day
            event.endDate = day
        }
        let sheet = EKEventEditViewController()
        sheet.eventStore = store
        sheet.event = event
        sheet.editViewDelegate = context.coordinator
        return sheet
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let done: () -> Void

        init(done: @escaping () -> Void) {
            self.done = done
        }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            done()
        }
    }
}

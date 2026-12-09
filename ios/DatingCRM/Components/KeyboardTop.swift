import SwiftUI
import UIKit

/// How far the keyboard reaches up from the bottom of the screen, from UIKit's own keyboard frame. On iOS 26 the
/// keyboard's safe area that SwiftUI lays out against sits a few points under the keyboard's visible top whenever the
/// keyboard has a bar over its keys (word suggestions, or autofill such as "home +1 …"), and level with it otherwise.
/// A panel padded off that safe area then sits a different distance from the keyboard as the bar comes and goes.
/// The frame UIKit posts (`keyboardFrameEndUserInfoKey`) includes the bar, so a view that ignores the keyboard's
/// safe area and pads itself by `overlap` keeps one gap.
@MainActor @Observable
final class KeyboardTop {
    /// Points from the bottom of the screen to the top of the keyboard; 0 while it is down.
    private(set) var overlap: CGFloat = 0

    @ObservationIgnored nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init() {
        let names = [
            UIResponder.keyboardWillChangeFrameNotification,
            // Again once shown: the autofill bar can arrive after the keyboard.
            UIResponder.keyboardDidChangeFrameNotification,
            UIResponder.keyboardWillHideNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
                let duration = note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
                let screen = (note.object as? UIScreen)?.bounds
                let hides = note.name == UIResponder.keyboardWillHideNotification
                MainActor.assumeIsolated {
                    self?.update(frame: frame, screen: screen, hides: hides, duration: duration ?? 0.25)
                }
            }
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    private func update(frame: CGRect?, screen: CGRect?, hides: Bool, duration: Double) {
        guard let frame else { return }
        let height = screen?.height ?? frame.maxY
        let overlap = hides ? 0 : max(0, height - frame.minY)
        guard overlap != self.overlap else { return }
        // The keyboard's own curve, near enough: a critically damped spring over its duration.
        withAnimation(.spring(duration: max(duration, 0.2), bounce: 0)) { self.overlap = overlap }
    }
}

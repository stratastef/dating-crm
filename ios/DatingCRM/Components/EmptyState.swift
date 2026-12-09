import SwiftUI

/// A screen with nothing in it yet, said one way everywhere: what will show up here, in the serif voice used for
/// explanations, and the one action that fills it. `top` is an optional mark above the title (Review's closed hour
/// ring, the faces of who's writing back go in `extra`). Left-aligned like the page it sits on, or centered for a
/// screen that is only this (`centered`).
struct EmptyState<Top: View, Extra: View, Actions: View>: View {
    let title: String
    let message: String?
    let centered: Bool
    let top: Top
    let extra: Extra
    let actions: Actions

    init(
        _ title: String, message: String? = nil, centered: Bool = false,
        @ViewBuilder top: () -> Top,
        @ViewBuilder extra: () -> Extra,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.message = message
        self.centered = centered
        self.top = top()
        self.extra = extra()
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: Space.l) {
            top
            VStack(alignment: centered ? .center : .leading, spacing: Space.s) {
                Text(title)
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let message {
                    Text(message)
                        .font(.lede)
                        .foregroundStyle(.secondaryText)
                }
            }
            .multilineTextAlignment(centered ? .center : .leading)
            extra
            VStack(spacing: Space.s) {
                actions
            }
            .padding(.top, Space.xs)
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .padding(.vertical, Space.xl)
    }
}

extension EmptyState where Top == EmptyView, Extra == EmptyView {
    init(_ title: String, message: String? = nil, centered: Bool = false, @ViewBuilder actions: () -> Actions) {
        self.init(title, message: message, centered: centered, top: { EmptyView() }, extra: { EmptyView() }, actions: actions)
    }
}

extension EmptyState where Top == EmptyView, Extra == EmptyView, Actions == EmptyView {
    init(_ title: String, message: String? = nil, centered: Bool = false) {
        self.init(title, message: message, centered: centered) { EmptyView() }
    }
}

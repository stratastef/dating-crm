import SwiftUI

/// Something failed, shown right under what failed: a soft red card, the words (`FriendlyError` or the screen's own
/// "The rating didn't save."), and Try again when there is something to try again. Without `retry` it only says so.
/// Fits a list row or a stack; the button is borderless, so it can share a row with a text field.
struct InlineError: View {
    let text: String
    var retry: (() async -> Void)?

    init(text: String, retry: (() async -> Void)? = nil) {
        self.text = text
        self.retry = retry
    }

    @State private var retrying = false

    var body: some View {
        HStack(spacing: Space.s) {
            Circle()
                .fill(.red)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let retry {
                Button {
                    retrying = true
                    Task {
                        await retry()
                        retrying = false
                    }
                } label: {
                    Text("Try again")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .padding(.horizontal, Space.m)
                        .frame(minHeight: 30)
                        .background(Color.primary, in: .capsule)
                        .frame(minHeight: 44)  // the tap target
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .disabled(retrying)
                .opacity(retrying ? 0.5 : 1)
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, retry == nil ? Space.m : Space.xs + 2)
        .padding(.vertical, retry == nil ? Space.m : 0)
        .frame(minHeight: 44)
        .background(Color.red.opacity(0.12), in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.red.opacity(0.35)) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        .accessibilityAction(named: "Try again") {
            if let retry { Task { await retry() } }
        }
    }
}

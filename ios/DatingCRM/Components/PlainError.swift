import SwiftUI

/// An error said plainly, for people: what happened and what to do. The technical part (the status, the route, what
/// the server or the dating app answered) waits behind a "Details" tap, for us.
struct PlainError: View {
    let text: String
    var details: String?

    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(text).foregroundStyle(Color.primary).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
            }
            if let details, !details.isEmpty {
                if showsDetails {
                    Text(details)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                } else {
                    Button("Details") { withAnimation(.snappy) { showsDetails = true } }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondaryText)
                        .frame(minHeight: 32)
                        .accessibilityHint("Shows the technical reason")
                }
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A new error starts with its details folded again.
        .onChange(of: text) { showsDetails = false }
    }
}

extension APIError {
    /// "403 from POST /sign-in/code: invite_code_needed", for a "Details" tap.
    var details: String {
        var line = "\(status)"
        if let route { line += " from \(route)" }
        if let detail, !detail.isEmpty { line += ": \(detail)" }
        return line
    }
}

/// The technical side of any error, for a "Details" tap: an `APIError`'s status, route and answer, or the system's
/// own description (a lost connection, a timeout).
func errorDetails(_ error: Error) -> String {
    if let api = error as? APIError { return api.details }
    let ns = error as NSError
    return "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
}

import SwiftUI

/// A draft in the chat, drawn as the user's next bubble: dashed in the accent, because it waits on the user. A take
/// they picked (Write another) gets a solid border.
struct DraftBubble<Content: View>: View {
    var chosen = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(Color.accent.opacity(chosen ? 0.16 : 0.08), in: .rect(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(Color.accent, style: StrokeStyle(lineWidth: chosen ? 2 : 1.5, dash: chosen ? [] : [5, 4]))
            }
            .contentShape(.rect(cornerRadius: 20))
    }
}

/// Under the draft bubble: the AI draft marker, when it is best sent, and the persona it was written in.
struct DraftCaption: View {
    let draft: Draft

    var body: some View {
        AdaptiveStack(spacing: 6) {
            AIMarker(.draft)
            if let at = draft.suggestedSendAt {
                Text("Best sent \(RelativeTime.around(at))")
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
            }
            if let written = draft.persona {
                Text("as \(written)")
                    .font(.footnote)
                    .foregroundStyle(.secondaryText)
            }
        }
    }
}

/// Why this reply: what Goodhour went on for the draft. When it is best sent and why, the persona and why, and the
/// match read it wrote from.
struct WhyThisReply: View {
    let client: APIClient
    let card: Card
    let draft: Draft
    let persona: PersonaState?

    @Environment(\.dismiss) private var dismiss
    @State private var read: [Inference] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(draft.text).fontDesign(.serif)
                }
                if let at = draft.sendAt {
                    Section("Timing") {
                        Text("Best sent \(RelativeTime.around(at))")
                        if let reason = draft.timingReason, !reason.isEmpty {
                            Text(reason.prefix(1).uppercased() + reason.dropFirst()).foregroundStyle(.secondaryText)
                        }
                    }
                }
                if let persona, let name = draft.persona ?? persona.persona {
                    Section("Persona") {
                        Text("Written as \(name)\(persona.automatic ? ", picked automatically" : ", your pick")")
                        if let reason = persona.reason, !reason.isEmpty {
                            Text(reason).foregroundStyle(.secondaryText)
                        }
                    }
                }
                if !read.isEmpty {
                    Section("What Goodhour knows about \(card.name)") {
                        ForEach(read) { inference in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(inference.title).font(.subheadline.weight(.semibold))
                                Text(inference.text)
                                Text(inference.confidenceWord).font(.footnote).foregroundStyle(.secondaryText)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle("Why this reply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { dismiss() }
            }
        }
        .presentationDetents([.medium, .large])
        .task { read = (try? await client.read(cardID: card.id)) ?? [] }
    }
}

import SwiftUI

/// The match read on a card's Details page, as one rounded group signed once by Goodhour: each inference's kind with a
/// three-bar meter for its confidence (Sure, Likely, Guess), the value, and its evidence in the serif. A tap corrects
/// it; Read again in the title reads the match again.
struct ReadSection: View {
    let client: APIClient
    let cardID: Int

    @State private var read: [Inference] = []
    // True from the start, so the first load shows the skeleton, not a flash of "Read match".
    @State private var reading = true
    @State private var correcting: Inference?
    @State private var correction = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GroupLabel(title: "Goodhour's read", icon: "sparkles") {
                Button(read.isEmpty ? "Read match" : "Read again") {
                    Task { await load { try await client.makeRead(cardID: cardID) } }
                }
                .foregroundStyle(.accent)
                .disabled(reading)
            }
            .accessibilityElement(children: .contain)
            .padding(.bottom, 4)
            if let error {
                ErrorRow(text: error) { await load { try await client.read(cardID: cardID) } }
            }
            // On the first load, and while Claude reads the match for the first time.
            if reading && read.isEmpty && error == nil {
                SkeletonRows(kind: .text, count: 2)
            }
            ForEach(Array(read.enumerated()), id: \.element.id) { index, inference in
                if index > 0 { Divider() }
                Button {
                    correction = inference.text
                    correcting = inference
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(inference.title)
                            if inference.corrected == nil {
                                ConfidenceMeter(confidence: inference.confidence)
                            } else {
                                Text("Corrected by you")
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondaryText)
                        Text(inference.text)
                        if !inference.evidence.isEmpty {
                            Text(inference.evidence).font(.footnote).fontDesign(.serif).foregroundStyle(.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(inference.title), \(inference.corrected == nil ? inference.confidenceWord : "corrected by you"): \(inference.text)")
                .accessibilityHint("Corrects this inference")
            }
        }
        .detailsGroup()
        .task {
            await load { try await client.read(cardID: cardID) }
        }
        .alert("Correct \(correcting?.title.lowercased() ?? "")", isPresented: isCorrecting) {
            TextField("Correction", text: $correction)
            Button("Save") {
                Task { await saveCorrection() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var isCorrecting: Binding<Bool> {
        Binding(get: { correcting != nil }, set: { if !$0 { correcting = nil } })
    }

    private func load(_ fetch: () async throws -> [Inference]) async {
        reading = true
        defer { reading = false }
        do {
            read = try await fetch()
            error = nil
        } catch {
            self.error = "The match read did not load. Check your connection, then tap to try again."
        }
    }

    private func saveCorrection() async {
        guard let inference = correcting, !correction.isEmpty else { return }
        do {
            let corrected = try await client.correct(inferenceID: inference.id, text: correction)
            read = read.map { $0.id == corrected.id ? corrected : $0 }
            error = nil
        } catch {
            self.error = "The correction was not saved. Check your connection, then correct it again."
        }
    }
}

/// Confidence as three bars in the accent: three for Sure, two for Likely, one for a Guess (the server's words).
struct ConfidenceMeter: View {
    let confidence: Double

    var body: some View {
        let filled = confidence >= 0.8 ? 3 : confidence >= 0.5 ? 2 : 1
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { bar in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(bar < filled ? Color.accent : Color(uiColor: .systemGray4))
                    .frame(width: 5, height: 9)
            }
        }
        .accessibilityHidden(true)
    }
}

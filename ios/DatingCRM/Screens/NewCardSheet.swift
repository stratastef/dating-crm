import SwiftUI

/// Adds a match by hand, for an app Goodhour can't read yet: their name, where the user met them as chips, and how
/// far along it is as a track to tap.
struct NewCardSheet: View {
    let client: APIClient
    let onAdded: (Card) -> Void

    /// Where the user met them. The server keys a card's app by its lowercase name, as in `tinder`.
    static let places = ["Tinder", "Bumble", "Hinge", "Raya", "In person"]

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    /// One of `places`, or nil while "Other…" is picked or nothing is.
    @State private var place: String?
    @State private var other = ""
    @State private var typingOther = false
    @State private var stage = Stage.matched
    @State private var error: String?
    @State private var adding = false
    @FocusState private var focus: Field?

    private enum Field { case name, other }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("For a match on an app Goodhour can\u{2019}t read yet. You keep the chat there; this card keeps the plan.")
                        .font(.system(.subheadline, design: .serif))
                        .foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 14)
                    if let error {
                        Text(error).font(.subheadline).foregroundStyle(.red).padding(.bottom, 10)
                    }
                    TextField("Their name", text: $name)
                        .textContentType(.name)
                        .focused($focus, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focus = nil }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 14))
                    label("Where you met")
                    FlowLayout(spacing: 6) {
                        ForEach(Self.places, id: \.self) { each in
                            chip(each, on: place == each) {
                                place = each
                                typingOther = false
                            }
                        }
                        chip(typingOther && !other.isEmpty ? other : "Other\u{2026}", on: typingOther) {
                            place = nil
                            typingOther = true
                            focus = .other
                        }
                    }
                    if typingOther {
                        TextField("App name", text: $other)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .other)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 12))
                            .padding(.top, 8)
                    }
                    label("How far along")
                    StageSteps(stage: $stage)
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Add a match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await add() } }
                        .disabled(trimmed(name).isEmpty || app == nil || adding)
                }
            }
            .onAppear { focus = .name }
        }
        .presentationDetents([.medium, .large])
    }

    /// The app as the server keys it, or nil until one is picked.
    private var app: String? {
        if let place { return place.lowercased() }
        let typed = trimmed(other).lowercased()
        return typingOther && !typed.isEmpty ? typed : nil
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondaryText)
            .padding(.top, 20)
            .padding(.bottom, 8)
    }

    private func chip(_ title: String, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(on ? Color(uiColor: .systemBackground) : Color.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(on ? Color.primary : Color(uiColor: .tertiarySystemFill), in: .capsule)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .haptic(.tick, trigger: on)
    }

    private func add() async {
        guard let app else { return }
        adding = true
        defer { adding = false }
        do {
            onAdded(try await client.addCard(name: trimmed(name), app: app, stage: stage))
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
    }
}

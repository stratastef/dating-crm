import SwiftUI

/// The welcome carousel: four full-screen pages on the brand glow that open onboarding, each one idea with a small
/// drawing of the real screen. A new account sees it after the welcome and before setup; You > Help > Replay the tour
/// shows it again before the guided tour. Swipe or Continue moves on, Skip or Start ends it.
struct WelcomeCarousel: View {
    struct Page: Equatable {
        let art: Art
        let title: String
        let body: String
    }

    enum Art { case mark, review, pipeline, autonomy }

    static let pages: [Page] = [
        Page(
            art: .mark, title: "Your dating life, in one calm place.",
            body: "Goodhour keeps your chats, matches and dates together, and tells you what needs you."),
        Page(
            art: .review, title: "Replies wait for your Send.",
            body: "Goodhour drafts them in your voice and they wait in Review. With Copilot, nothing reaches a match until you send it."),
        Page(
            art: .pipeline, title: "Every match, in order.",
            body: "The Pipeline groups your matches by who acts next, so no good chat goes quiet by accident."),
        Page(
            art: .autonomy, title: "You set how much it does alone.",
            body: "Job by job: Off, Copilot or Autopilot. Change it any time, and Pause stops everything at once."),
    ]

    let finish: () -> Void

    @Environment(\.motionReduced) private var motionReduced
    @State private var page = 0
    @State private var haptic: Haptic?

    private var isLast: Bool { page == Self.pages.count - 1 }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            CarouselGlow().ignoresSafeArea()
            TabView(selection: $page) {
                ForEach(Self.pages.indices, id: \.self) { i in
                    CarouselPage(page: Self.pages[i]).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            controls
        }
        .haptic(haptic)
        .onChange(of: page) { haptic = Haptic(.tap) }
    }

    private var controls: some View {
        VStack(spacing: 18) {
            HStack(spacing: 6) {
                ForEach(Self.pages.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                        .frame(width: i == page ? 16 : 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Page \(page + 1) of \(Self.pages.count)")
            Button(isLast ? "Start" : "Continue") {
                if isLast {
                    haptic = Haptic(.press)
                    finish()
                } else {
                    withAnimation(motionReduced ? .easeInOut(duration: 0.2) : .spring(duration: 0.4)) { page += 1 }
                }
            }
            .buttonStyle(.primaryCapsule)
            Button("Skip") {
                haptic = Haptic(.tap)
                finish()
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.secondaryText)
            .frame(minHeight: 44)
            .opacity(isLast ? 0 : 1)
            .disabled(isLast)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 8)
        .animation(.easeInOut(duration: 0.2), value: page)
    }
}

/// One page: the drawing in the upper half, then the title and one or two sentences in New York.
private struct CarouselPage: View {
    let page: WelcomeCarousel.Page

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: 0)
            art
                .frame(maxWidth: .infinity, minHeight: 280, maxHeight: 340)
            Text(page.title)
                .font(.largeTitle.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(page.body)
                .font(.title3)
                .fontDesign(.serif)
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Color.clear.frame(height: 150)  // the controls
        }
        .padding(.horizontal, 28)
        .padding(.top, 24)
    }

    @Environment(\.welcomeHandoff) private var handoff

    @ViewBuilder private var art: some View {
        switch page.art {
        case .mark:
            // The welcome's mark glides into this one: report where it is, and stay hidden until it has landed.
            HourMark().frame(width: 96, height: 96)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { handoff?.target = $0 }
                .opacity(handoff.map { $0.landed } ?? true ? 1 : 0)
        case .review:
            ArtCard {
                Text("Mia, 29").font(.headline)
                Text("Which exhibit?")
                    .font(.subheadline)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 12))
                HStack(spacing: 8) {
                    Text("Dismiss").frame(maxWidth: .infinity, minHeight: 32)
                        .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
                    Text("Send").foregroundStyle(Color(uiColor: .systemBackground))
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(.primary, in: .capsule)
                }
                .font(.footnote.weight(.semibold))
            }
            .rotationEffect(.degrees(-3))
        case .pipeline:
            ArtCard {
                Text("Waiting for you").font(.subheadline.weight(.semibold)).foregroundStyle(.accent)
                ArtRow(initial: "M", name: "Mia", line: "Reply ready in Review")
                Text("Handled by autopilot").font(.subheadline.weight(.semibold)).padding(.top, 4)
                ArtRow(initial: "J", name: "Jonas", line: "Autopilot replied 10m ago")
                ArtRow(initial: "L", name: "Lena", line: "Planned for 20:15")
            }
            .rotationEffect(.degrees(2))
        case .autonomy:
            ArtCard {
                ForEach([("Chat", "Copilot"), ("Swipe", "Copilot"), ("Profiles", "Off")], id: \.0) { job, level in
                    HStack {
                        Text(job).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(level)
                            .font(.subheadline)
                            .foregroundStyle(level == "Off" ? AnyShapeStyle(.secondaryText) : AnyShapeStyle(.accent))
                    }
                    .frame(minHeight: 30)
                    Divider()
                }
                HStack {
                    Text("Pause all").font(.subheadline.weight(.semibold))
                    Spacer()
                    // A switch, off.
                    Capsule()
                        .fill(Color(uiColor: .tertiarySystemFill))
                        .frame(width: 44, height: 26)
                        .overlay(alignment: .leading) {
                            Circle().fill(.white).frame(width: 22, height: 22).padding(.leading, 2)
                        }
                }
                .frame(minHeight: 30)
            }
            .rotationEffect(.degrees(-2))
        }
    }
}

/// A small screen drawing on a solid card.
private struct ArtCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(14)
            .frame(width: 270, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: .rect(cornerRadius: 22))
            .shadow(color: .black.opacity(0.35), radius: 20, y: 12)
            .accessibilityHidden(true)
    }
}

private struct ArtRow: View {
    let initial: String
    let name: String
    let line: String

    var body: some View {
        HStack(spacing: 10) {
            Text(initial)
                .fontDesign(.serif)
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color.accent.opacity(0.55), in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline.weight(.semibold))
                Text(line).font(.caption).foregroundStyle(.secondaryText)
            }
        }
    }
}

/// The brand glow behind the pages: accent at the top fading into the page, the same palette as Today's field.
private struct CarouselGlow: View {
    var body: some View {
        let page = Color(uiColor: .systemBackground)
        MeshGradient(
            width: 3, height: 3,
            points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.5, 0.5], [1, 0.4], [0, 1], [0.5, 1], [1, 1]],
            colors: [
                .accent.opacity(0.6), .accent.opacity(0.4), Color(red: 0.93, green: 0.28, blue: 0.6).opacity(0.4),
                .accent.opacity(0.2), .accent.opacity(0.12), Color(red: 0.93, green: 0.28, blue: 0.6).opacity(0.15),
                page, page, page,
            ]
        )
        .accessibilityHidden(true)
    }
}

import SwiftUI

/// The two Swipe styles (ADR 0004) as two tiles side by side, each with a small drawing of the screen it opens: the
/// onboarding step's answer. Under You the same choice is `SwipeLayoutSection`.
struct SwipeStyleChoice: View {
    let selected: SwipeLayout
    let choose: (SwipeLayout) -> Void

    var body: some View {
        AdaptiveStack(spacing: 10) {
            ForEach(SwipeLayout.allCases) { layout in
                Button {
                    SetupHaptics.choice()
                    choose(layout)
                } label: {
                    tile(layout)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selected == layout ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    private func tile(_ layout: SwipeLayout) -> some View {
        let on = selected == layout
        return VStack(alignment: .leading, spacing: 10) {
            SwipeStylePreview(layout: layout)
                .frame(height: 92)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            Text(layout.title).font(.headline)
            Text(layout.summary)
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(on ? 0.10 : 0.04), in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20).strokeBorder(on ? Color.primary : .clear, lineWidth: 2)
        }
        .contentShape(.rect(cornerRadius: 20))
    }
}

/// A small drawing of a Swipe style: a tilted card on a stack for the deck, a grid of ticked faces for the sorted
/// grid. Shapes only, so it needs no photos.
struct SwipeStylePreview: View {
    let layout: SwipeLayout

    var body: some View {
        switch layout {
        case .deck:
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(.secondary.opacity(0.25))
                    .frame(width: 54, height: 76)
                    .offset(y: -4)
                RoundedRectangle(cornerRadius: 9).fill(.accentSoft)
                    .overlay(alignment: .bottomLeading) {
                        Capsule().fill(.accent).frame(width: 30, height: 5).padding(8)
                    }
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.accent).padding(6)
                    }
                    .frame(width: 58, height: 80)
                    .rotationEffect(.degrees(8))
                    .offset(x: 10)
            }
        case .sorted:
            Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(0..<2) { row in
                    GridRow {
                        ForEach(0..<3) { column in
                            let off = false  // the grid opens ticked; changes happen in the deck
                            RoundedRectangle(cornerRadius: 6)
                                .fill(off ? AnyShapeStyle(.secondary.opacity(0.2)) : AnyShapeStyle(.accentSoft))
                                .frame(width: 26, height: 34)
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: off ? "xmark.circle.fill" : "checkmark.circle.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(off ? Color.secondaryText : Color.accent)
                                        .padding(2)
                                }
                        }
                    }
                }
            }
        }
    }
}

import SwiftUI

/// A person's face in a row: the lead photo at 48 pt (a skeleton while it loads), or their initial in New York on
/// the soft accent.
struct Avatar: View {
    let name: String
    let photo: URL?
    /// 48 pt in rows; smaller in a navigation bar.
    var size: CGFloat = 48

    var body: some View {
        // While the photo loads, a shimmering skeleton; with no photo or if it fails, the monogram.
        CachedAsyncImage(url: photo) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill().blurredFace()
            } else if photo != nil, phase.error == nil {
                Circle().fill(.skeleton).skeleton()
            } else {
                Text(name.prefix(1).uppercased())
                    .font(.system(size: size * 0.44, weight: .semibold, design: .serif))
                    .foregroundStyle(.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.accentSoft)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        // In a list row, the separator starts past the avatar, under the text 14 pt after it.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.trailing] + 14 }
        // The row says the name.
        .accessibilityHidden(true)
    }
}

import SwiftUI

/// A face that fills its frame: the photo, a skeleton while it loads, or the person's initial in New York on the soft
/// accent (ADR 0009). For Review items and the card header; rows use `Avatar`.
struct FacePhoto: View {
    let name: String
    let photo: URL?

    var body: some View {
        // While the photo loads, a shimmering skeleton; with no photo or if it fails, the monogram.
        Color.accentSoft
            .overlay {
                AsyncImage(url: photo) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill().blurredFace()
                    } else if photo != nil, phase.error == nil {
                        Rectangle().fill(Color(uiColor: .systemBackground)).overlay(Color.skeleton).skeleton()
                    } else {
                        Text(name.prefix(1).uppercased())
                            .font(.system(size: 96, weight: .semibold, design: .serif))
                            .foregroundStyle(.accent)
                            .padding(.top, 18)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
            }
            .clipped()
            // The item says the name.
            .accessibilityHidden(true)
    }
}

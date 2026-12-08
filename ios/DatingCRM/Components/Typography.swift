import SwiftUI

// The type scale and spacing (docs/modules/ios-app-shell.md, "Type and spacing"). One header per screen, one hero
// number at most, and every gap from `Space`, so screens line up with each other.
//
// | Role | Font | Use |
// | display | `.display(size:)`: SF Pro Rounded bold, 64 pt scaled | The one hero number on a screen |
// | pageTitle | `.pageTitle`: New York semibold, title | A screen's header when it has no navigation title: the greeting |
// | lede | `.lede`: New York, body | A warm line under the header, explanations, empty states |
// | section | `.headline` | Section headers, row titles |
// | body | `.body` | Running text |
// | meta | `.subheadline` in `.secondaryText` | Second lines, times, counts |
// | caption | `.caption` | Small print, chat timestamps |

/// The spacing steps, in points. Gaps between blocks use these; nothing in between.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

extension Font {
    /// The one hero number on a screen, at `size` (scale it with `@ScaledMetric`).
    static func display(size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }
    /// A screen's own header when it has no navigation title.
    static var pageTitle: Font { .system(.title, design: .serif, weight: .semibold) }
    /// A warm line under the header, an explanation or an empty state.
    static var lede: Font { .system(.body, design: .serif) }
}

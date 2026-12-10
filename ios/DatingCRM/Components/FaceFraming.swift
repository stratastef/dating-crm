import ImageIO
import SwiftUI
import UIKit
import Vision

/// Face-aware framing for photos with a plate over their lower part: the face lands in the open part above the
/// plate (the window) instead of behind the glass. Vision finds the face on the phone; nothing leaves it.
enum FaceFraming {
    /// Where to draw an image of `imageSize` in a frame of `frame` whose top `window` points are not covered.
    /// `face` is the face's box in the image, normalized with the origin at the top left; nil when none was found.
    ///
    /// The image covers the whole frame when that keeps the face inside the window. Otherwise it covers only the
    /// width and the window, with the face centered in the window, and the caller fills the rest of the frame.
    /// With no face it covers the frame, centered: the plain aspect fill.
    static func rect(imageSize: CGSize, face: CGRect?, frame: CGSize, window: CGFloat) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, frame.width > 0, frame.height > 0 else { return .zero }
        let window = min(max(window, 0), frame.height)
        let full = max(frame.width / imageSize.width, frame.height / imageSize.height)
        guard let face, window > 0 else {
            return placed(imageSize, scale: full, focus: CGPoint(x: 0.5, y: 0.5), at: frame.height / 2,
                          frame: frame, cover: frame.height)
        }
        let focus = CGPoint(x: face.midX, y: face.midY)
        let covering = placed(imageSize, scale: full, focus: focus, at: window / 2, frame: frame, cover: frame.height)
        if covering.minY + face.maxY * covering.height <= window {
            return covering
        }
        let fitting = max(frame.width / imageSize.width, window / imageSize.height)
        return placed(imageSize, scale: fitting, focus: focus, at: window / 2, frame: frame, cover: window)
    }

    /// The image at `scale`, with `focus` (normalized) as near the middle of the width and as near `y` as it can go
    /// while still covering the width and the top `cover` points.
    private static func placed(
        _ size: CGSize, scale: CGFloat, focus: CGPoint, at y: CGFloat, frame: CGSize, cover: CGFloat
    ) -> CGRect {
        let width = size.width * scale, height = size.height * scale
        let minX = min(0, max(frame.width - width, frame.width / 2 - focus.x * width))
        let minY = min(0, max(cover - height, y - focus.y * height))
        return CGRect(x: minX, y: minY, width: width, height: height)
    }

    /// The largest face in the image, normalized with the origin at the top left, or nil. Runs off the main actor.
    nonisolated static func detectFace(in data: Data) -> CGRect? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let raw = properties?[kCGImagePropertyOrientation] as? UInt32
        return detectFace(in: image, orientation: raw.flatMap(CGImagePropertyOrientation.init(rawValue:)) ?? .up)
    }

    /// The same for a decoded image, as `PhotoCache` keeps them.
    nonisolated static func detectFace(in image: UIImage) -> CGRect? {
        guard let cgImage = image.cgImage else { return nil }
        let orientation: CGImagePropertyOrientation = switch image.imageOrientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
        return detectFace(in: cgImage, orientation: orientation)
    }

    nonisolated private static func detectFace(in image: CGImage, orientation: CGImagePropertyOrientation) -> CGRect? {
        let request = VNDetectFaceRectanglesRequest()
        do {
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        } catch {
            return nil
        }
        guard let box = request.results?.max(by: { $0.boundingBox.area < $1.boundingBox.area })?.boundingBox else {
            return nil
        }
        // Vision's origin is the bottom left.
        return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
    }
}

private extension CGRect {
    nonisolated var area: CGFloat { width * height }
}

/// A photo loaded once with its face found, kept for the session so scrolling back does not run Vision again. The
/// photo itself comes from `PhotoCache`, so it also survives a relaunch.
@Observable
final class FramedPhotoLoader {
    struct Loaded {
        let image: UIImage
        let face: CGRect?
    }

    private final class Entry {
        let loaded: Loaded
        init(_ loaded: Loaded) { self.loaded = loaded }
    }

    private static let cache = NSCache<NSURL, Entry>()
    private static let detection = DispatchQueue(label: "FramedPhotoLoader.detection", qos: .userInitiated)

    private(set) var loaded: Loaded?

    /// The photo with its face if both are in memory: what `FramedPhoto` shows on its first frame.
    static func cached(_ url: URL?) -> Loaded? {
        url.flatMap { cache.object(forKey: $0 as NSURL)?.loaded }
    }

    /// Loads the photo and finds its face ahead of time, so its screen opens with it framed.
    static func warm(_ urls: [URL]) async {
        await PhotoCache.warm(urls)
        for url in urls where cached(url) == nil { _ = await framed(url) }
    }

    func load(_ url: URL?) async {
        guard let url else { loaded = nil; return }
        if let cached = Self.cached(url) {
            loaded = cached
            return
        }
        loaded = nil
        loaded = await Self.framed(url)
    }

    private static func framed(_ url: URL) async -> Loaded? {
        guard let image = await PhotoCache.image(url) else { return nil }
        // Vision blocks its thread, so it runs on its own serial queue: on the Swift pool, a grid of 20 photos took
        // every cooperative thread and nothing async could finish.
        let face = await withCheckedContinuation { continuation in
            detection.async { continuation.resume(returning: FaceFraming.detectFace(in: image)) }
        }
        let result = Loaded(image: image, face: face)
        cache.setObject(Entry(result), forKey: url as NSURL)
        return result
    }
}

/// A photo that fills its frame with the face in the top `window` points. When the photo cannot both cover the
/// frame and keep the face there, the rest of the frame is the same photo, blurred, so a glass plate over it still
/// sits on the photo. Shows `placeholder` while it loads, if it fails and when there is no photo.
struct FramedPhoto<Placeholder: View>: View {
    let url: URL?
    let window: CGFloat
    @ViewBuilder let placeholder: Placeholder

    @State private var loader = FramedPhotoLoader()

    var body: some View {
        GeometryReader { geometry in
            // From the cache on the first frame, before the task below has run.
            if let loaded = FramedPhotoLoader.cached(url) ?? loader.loaded {
                let rect = FaceFraming.rect(
                    imageSize: loaded.image.size, face: loaded.face, frame: geometry.size, window: window)
                let fades = rect.maxY < geometry.size.height
                ZStack(alignment: .topLeading) {
                    if fades {
                        Image(uiImage: loaded.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .blur(radius: 28, opaque: true)
                    }
                    Image(uiImage: loaded.image)
                        .resizable()
                        .frame(width: rect.width, height: rect.height)
                        .mask {
                            // Fades into the blurred fill where the photo stops short of the frame's bottom.
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: fades ? 0.85 : 1),
                                    .init(color: fades ? .clear : .black, location: 1),
                                ],
                                startPoint: .top, endPoint: .bottom)
                        }
                        .offset(x: rect.minX, y: rect.minY)
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .clipped()
                .blurredFace()
            } else {
                placeholder.frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .task(id: url) { await loader.load(url) }
    }
}

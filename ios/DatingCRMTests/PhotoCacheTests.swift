import Foundation
import Testing
import UIKit
@testable import DatingCRM

// A photo loaded once is in memory for the next view's first frame, and back from disk after memory is gone.
@Suite(.serialized) struct PhotoCacheTests {
    /// A small PNG on disk: `URLSession` reads file URLs, so no server is needed.
    private func photoFile() throws -> URL {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let url = URL.temporaryDirectory.appending(path: "photo-\(UUID().uuidString).png")
        try #require(image.pngData()).write(to: url)
        return url
    }

    @Test func aLoadedPhotoIsInMemoryForTheNextFirstFrame() async throws {
        let url = try photoFile()
        #expect(PhotoCache.cached(url) == nil)
        #expect(await PhotoCache.image(url) != nil)
        #expect(PhotoCache.cached(url) != nil)
        PhotoCache.clear()
    }

    @Test func aPhotoComesBackFromDiskWhenTheOriginalIsGone() async throws {
        let url = try photoFile()
        _ = await PhotoCache.image(url)
        try FileManager.default.removeItem(at: url)
        PhotoCache.clearMemory()
        #expect(PhotoCache.cached(url) == nil)
        #expect(await PhotoCache.image(url) != nil)
        PhotoCache.clear()
    }

    @Test func signingOutForgetsThePhotos() async throws {
        let url = try photoFile()
        _ = await PhotoCache.image(url)
        try FileManager.default.removeItem(at: url)
        PhotoCache.clear()
        #expect(PhotoCache.cached(url) == nil)
        #expect(await PhotoCache.image(url) == nil)
    }
}

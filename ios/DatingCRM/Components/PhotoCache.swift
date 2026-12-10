import CryptoKit
import SwiftUI
import UIKit

/// Match photos, kept so a photo seen once shows on the first frame next time instead of flashing in. Two levels:
/// decoded images in memory for this launch (the system empties them under memory pressure), and the files on disk
/// in Caches, so they survive a relaunch. Keyed by URL: a match's photo URLs do not change. `MainTabView` warms it
/// for every tab once the tabs' data is in (`TabCache.prefetch()`). Signing out empties it.
enum PhotoCache {
    nonisolated(unsafe) private static let memory: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 150 * 1024 * 1024  // bytes of decoded pixels
        return cache
    }()
    /// One download per URL at a time, however many views ask.
    private static var loading: [URL: Task<UIImage?, Never>] = [:]
    /// Files untouched this long are deleted at launch.
    nonisolated private static let keepFor: TimeInterval = 30 * 24 * 3600

    nonisolated private static var folder: URL {
        URL.cachesDirectory.appending(path: "Photos", directoryHint: .isDirectory)
    }

    /// The photo if it is already in memory: what a view shows on its first frame.
    static func cached(_ url: URL?) -> UIImage? {
        url.flatMap { memory.object(forKey: $0 as NSURL) }
    }

    /// The photo from memory, else from disk, else downloaded and kept on both. Nil when it cannot be loaded.
    static func image(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        if let running = loading[url] { return await running.value }
        let task = Task.detached(priority: .userInitiated) { await fetch(url) }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        return image
    }

    /// Loads photos ahead of time, a few at once, so they show at once when their screen opens.
    static func warm(_ urls: [URL]) async {
        var seen: Set<URL> = []
        let urls = urls.filter { cached($0) == nil && seen.insert($0).inserted }
        await withTaskGroup(of: Void.self) { group in
            for (index, url) in urls.enumerated() {
                if index >= 4 { await group.next() }
                group.addTask { _ = await image(url) }
            }
        }
    }

    /// Empties both levels: at sign-out, so the next account sees none of these photos.
    static func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Empties memory only, as the system does under memory pressure.
    static func clearMemory() {
        memory.removeAllObjects()
    }

    /// Deletes files not used for `keepFor`. Once per launch, off the main actor.
    nonisolated static func prune() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let cutoff = Date.now.addingTimeInterval(-keepFor)
        for file in files {
            let used = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let used, used < cutoff { try? FileManager.default.removeItem(at: file) }
        }
    }

    nonisolated private static func file(for url: URL) -> URL {
        let hash = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: hash)
    }

    /// Off the main actor: reads or downloads, then decodes, so drawing the photo later costs nothing.
    nonisolated private static func fetch(_ url: URL) async -> UIImage? {
        let file = file(for: url)
        if let data = try? Data(contentsOf: file), let image = decoded(data) {
            // Marks it used, so pruning keeps it.
            try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: file.path)
            remember(image, for: url)
            return image
        }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let image = decoded(data) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        remember(image, for: url)
        return image
    }

    nonisolated private static func decoded(_ data: Data) -> UIImage? {
        guard let image = UIImage(data: data) else { return nil }
        return image.preparingForDisplay() ?? image
    }

    nonisolated private static func remember(_ image: UIImage, for url: URL) {
        let pixels = Int(image.size.width * image.scale * image.size.height * image.scale)
        memory.setObject(image, forKey: url as NSURL, cost: pixels * 4)
    }
}

/// `AsyncImage` with `PhotoCache` under it: a photo already in memory is there on the first frame, with no fade
/// and no placeholder. The same phases as `AsyncImage`.
struct CachedAsyncImage<Content: View>: View {
    let url: URL?
    @ViewBuilder let content: (AsyncImagePhase) -> Content

    /// The last load's result, for the URL it was for. Nil image: it failed.
    @State private var loaded: (url: URL, image: UIImage?)?

    var body: some View {
        content(phase)
            .task(id: url) {
                guard let url, PhotoCache.cached(url) == nil else { return }
                let image = await PhotoCache.image(url)
                if !Task.isCancelled { loaded = (url, image) }
            }
    }

    private var phase: AsyncImagePhase {
        guard let url else { return .empty }
        if let image = PhotoCache.cached(url) { return .success(Image(uiImage: image)) }
        guard let loaded, loaded.url == url else { return .empty }
        if let image = loaded.image { return .success(Image(uiImage: image)) }
        return .failure(URLError(.cannotDecodeContentData))
    }
}

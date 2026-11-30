import AppKit
import Foundation
@preconcurrency import QuickLookThumbnailing

/// Pure decisions behind the detail-header thumbnail (product-spec §4.0):
/// which tasks may request one and how a generated image is cached. Kept
/// free of QuickLook so they can be unit tested.
enum FileThumbnailPolicy {
    /// Only a completed task whose file still exists gets a thumbnail; every
    /// other task keeps its category badge. Table rows never call this.
    static func requestURL(
        for task: AppTask,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL? {
        TaskFileAccessPolicy.availableFileURL(for: task, fileExists: fileExists)
    }

    /// Cache key from the path, the file's modification date and the pixel
    /// size, so a replaced file or a different display scale never reuses a
    /// stale image.
    static func cacheKey(path: String, modificationDate: Date?, pointSize: CGFloat, scale: CGFloat) -> String {
        let stamp = modificationDate.map { String($0.timeIntervalSinceReferenceDate) } ?? "-"
        let pixels = Int((pointSize * max(scale, 1)).rounded(.up))
        return "\(path)|\(stamp)|\(pixels)"
    }
}

/// Generates file thumbnails on demand through QuickLookThumbnailing and
/// keeps a small in-memory cache. Requests come only from the task detail
/// header. Failures are silent (the caller falls back to the category badge)
/// and nothing here logs file names or paths.
@MainActor
final class FileThumbnailProvider {
    static let shared = FileThumbnailProvider()

    private let cache = NSCache<NSString, NSImage>()

    init() {
        cache.countLimit = 64
    }

    func thumbnail(for url: URL, pointSize: CGFloat, scale: CGFloat) async -> NSImage? {
        let modificationDate =
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let key =
            FileThumbnailPolicy.cacheKey(
                path: url.path,
                modificationDate: modificationDate,
                pointSize: pointSize,
                scale: scale
            ) as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let cgImage = await Self.generate(for: url, pointSize: pointSize, scale: scale),
            !Task.isCancelled
        else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: pointSize, height: pointSize))
        cache.setObject(image, forKey: key)
        return image
    }

    /// Bridges the completion-handler API; only the Sendable `CGImage`
    /// crosses back from QuickLook's callback queue.
    private nonisolated static func generate(for url: URL, pointSize: CGFloat, scale: CGFloat) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: pointSize, height: pointSize),
            scale: max(scale, 1),
            representationTypes: .thumbnail
        )
        return await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                continuation.resume(returning: representation?.cgImage)
            }
        }
    }
}

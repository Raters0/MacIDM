import AppKit
import SwiftUI

/// Leading 44 pt visual of the task detail header (product-spec §4.0): the
/// system thumbnail of a completed task's file when one can be generated,
/// otherwise the large category badge. Only the detail header uses this;
/// task-table rows never request thumbnails.
struct TaskHeaderVisual: View {
    let taskID: UUID
    let category: DownloadCategory
    /// Eligible file from `FileThumbnailPolicy.requestURL(for:)`; nil keeps
    /// the badge.
    let fileURL: URL?

    @Environment(\.displayScale) private var displayScale
    @State private var loaded: LoadedThumbnail?

    private static let side = CategoryBadge.Size.large.side

    private struct LoadedThumbnail {
        let taskID: UUID
        let path: String
        let image: NSImage
    }

    private struct RequestID: Hashable {
        let taskID: UUID
        let path: String?
        let scale: CGFloat
    }

    var body: some View {
        Group {
            // A result is shown only for the task and file it was generated
            // for, so a late answer for a previous selection never leaks in.
            if let loaded, loaded.taskID == taskID, loaded.path == fileURL?.path {
                Image(nsImage: loaded.image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.side, height: Self.side)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                            .strokeBorder(AppTheme.hairline, lineWidth: 1)
                    )
            } else {
                CategoryBadge(category: category, size: .large)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityHidden(true)
        // `.task(id:)` cancels the previous request when the selection or
        // file changes; the provider drops cancelled results.
        .task(id: RequestID(taskID: taskID, path: fileURL?.path, scale: displayScale)) {
            guard let fileURL else {
                loaded = nil
                return
            }
            let requestedTaskID = taskID
            let image = await FileThumbnailProvider.shared.thumbnail(
                for: fileURL,
                pointSize: Self.side,
                scale: displayScale
            )
            guard !Task.isCancelled else { return }
            loaded = image.map { LoadedThumbnail(taskID: requestedTaskID, path: fileURL.path, image: $0) }
        }
    }
}

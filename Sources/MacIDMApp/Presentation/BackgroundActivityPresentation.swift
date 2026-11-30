import Foundation

/// Text for the background yt-dlp indicators in the menu bar panel and the
/// main window's status bar: one short line, a tooltip listing every job,
/// and the time since the oldest job started.
enum BackgroundActivityPresentation {
    static func title(for kind: BackgroundActivity.Kind) -> String {
        switch kind {
        case .inspectingMedia: String(localized: "正在解析画质")
        case .fetchingTitle: String(localized: "正在读取视频标题")
        }
    }

    /// "正在解析画质 · youtube.com" for one job; a count for several.
    static func summary(for activities: [BackgroundActivity]) -> String {
        guard let first = activities.first else { return "" }
        guard activities.count == 1 else {
            return String(localized: "yt-dlp 正在后台处理 \(activities.count) 个链接")
        }
        return line(for: first)
    }

    /// One line per job, oldest first.
    static func tooltip(for activities: [BackgroundActivity]) -> String {
        activities.map(line(for:)).joined(separator: "\n")
    }

    /// "00:12" since the oldest job started; nil when nothing runs.
    static func elapsed(for activities: [BackgroundActivity], now: Date) -> String? {
        guard let oldest = activities.map(\.startedAt).min() else { return nil }
        return DisplayFormatting.duration(max(0, now.timeIntervalSince(oldest)))
    }

    private static func line(for activity: BackgroundActivity) -> String {
        activity.host.isEmpty ? title(for: activity.kind) : "\(title(for: activity.kind)) · \(activity.host)"
    }
}

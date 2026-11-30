import Foundation

/// One piece of yt-dlp work that runs outside every download task, so the
/// task list cannot show it: a quality inspection the Chrome extension asked
/// for, or the title lookup an Agent API request triggers (product-spec
/// §4.1). Only the host is kept for display; full URLs carry signed query
/// parameters and never reach the UI.
struct BackgroundActivity: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Format list for the extension's quality menu.
        case inspectingMedia
        /// Video title for an Agent API download without a filename.
        case fetchingTitle
    }

    let id: UUID
    let kind: Kind
    let host: String
    let startedAt: Date
}

/// Live list of running background yt-dlp work. Its own observable object
/// rather than a published property on `AppModel`, so starting or finishing
/// an inspection only re-renders the two small indicators that read it, not
/// every view observing the model.
@MainActor
final class BackgroundActivityCenter: ObservableObject {
    @Published private(set) var activities: [BackgroundActivity] = []

    /// Records a started job and returns its id; pair with `end(_:)` in a
    /// `defer` so a thrown error or a timeout never leaves a stale row.
    func begin(_ kind: BackgroundActivity.Kind, url: URL, now: Date = Date()) -> UUID {
        let activity = BackgroundActivity(id: UUID(), kind: kind, host: Self.displayHost(for: url), startedAt: now)
        activities.append(activity)
        return activity.id
    }

    func end(_ id: UUID) {
        activities.removeAll { $0.id == id }
    }

    /// Host without a leading "www." ("youtube.com"); "" when the URL has none.
    nonisolated static func displayHost(for url: URL) -> String {
        let host = (url.host ?? "").lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

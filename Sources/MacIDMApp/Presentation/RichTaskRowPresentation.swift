import Foundation

/// Presentation rules for the optional rich-row task list: cover/format chip
/// and inline action buttons (pause, resume, cancel, reveal, more).
enum RichTaskRowPresentation {
    enum InlineAction: String, Equatable, Sendable {
        case pause
        case resume
        case cancel
        case revealInFinder
        case more
    }

    /// Short uppercase format label for the row's cover badge and format chip
    /// (e.g. `MP4`, `MKV`, `ZIP`). Falls back to the category title when the
    /// file name has no usable extension or when filenames are redacted.
    static func formatBadge(for task: AppTask, redacted: Bool = false) -> String {
        guard !redacted else { return task.category.title }
        let ext = URL(fileURLWithPath: task.destinationPath).pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let asciiAlnum = ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if !ext.isEmpty, ext.count <= 6, asciiAlnum {
            return ext.uppercased()
        }
        return task.category.title
    }

    /// Ordered inline actions shown on the trailing edge of a rich row.
    /// CLI-managed rows keep only the read-only `.more` menu because their
    /// control plane stays in the terminal.
    static func inlineActions(
        for task: AppTask,
        status: AppTaskStatus,
        fileMissing: Bool
    ) -> [InlineAction] {
        guard !task.isCLIManaged else { return [.more] }
        var actions: [InlineAction] = []
        if [.queued, .probing, .running, .verifying].contains(status) {
            actions.append(.pause)
        } else if [.paused, .failed, .needsRestart, .storageError, .cancelled].contains(status) {
            actions.append(.resume)
        }
        if [.queued, .probing, .running, .pausing, .verifying, .paused].contains(status) {
            actions.append(.cancel)
        }
        if status == .completed, !fileMissing {
            actions.append(.revealInFinder)
        }
        actions.append(.more)
        return actions
    }
}

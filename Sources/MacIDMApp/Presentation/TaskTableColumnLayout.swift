import Foundation

/// Stable identifiers of the task table's optional columns, as persisted in
/// `AppSettings.hiddenTableColumns`.
enum TaskTableColumnID {
    static let filename = "filename"
    static let size = "size"
    /// The merged status + progress column (product-spec §4.1).
    static let statusProgress = "statusProgress"
    static let speed = "speed"
    static let duration = "duration"
    static let date = "date"
    /// Pre-merge identifiers still found in older preferences.
    static let legacyStatus = "status"
    static let legacyProgress = "progress"
}

/// Read-time normalization of the persisted column visibility list
/// (technical-spec §7.2). Only visibility is persisted; column order, widths
/// and sort live in view state and need no migration.
enum TaskTableColumnLayout {
    /// Maps a legacy identifier onto the column that replaced it.
    static func canonicalID(_ id: String) -> String {
        switch id {
        case TaskTableColumnID.legacyStatus, TaskTableColumnID.legacyProgress:
            TaskTableColumnID.statusProgress
        default:
            id
        }
    }

    /// Idempotent migration: the merged column is hidden only when it is
    /// already hidden under its new identifier, or when the user had hidden
    /// BOTH legacy columns. Hiding just one of them meant the user still
    /// wanted to see the other half, so the merged column stays visible.
    static func normalizedHiddenColumns(_ stored: [String]) -> [String] {
        let hidesMerged =
            stored.contains(TaskTableColumnID.statusProgress)
            || (stored.contains(TaskTableColumnID.legacyStatus)
                && stored.contains(TaskTableColumnID.legacyProgress))
        var result: [String] = []
        for id in stored {
            switch id {
            case TaskTableColumnID.legacyStatus, TaskTableColumnID.legacyProgress,
                TaskTableColumnID.statusProgress, TaskTableColumnID.filename:
                continue
            default:
                if !result.contains(id) { result.append(id) }
            }
        }
        if hidesMerged { result.append(TaskTableColumnID.statusProgress) }
        return result
    }

    static func isVisible(_ id: String, hiddenColumns stored: [String]) -> Bool {
        let canonical = canonicalID(id)
        guard canonical != TaskTableColumnID.filename else { return true }
        return !normalizedHiddenColumns(stored).contains(canonical)
    }

    /// Toggles one column and returns the list to persist, always in the
    /// normalized format. The filename column cannot be hidden.
    static func toggling(_ id: String, in stored: [String]) -> [String] {
        let canonical = canonicalID(id)
        var hidden = normalizedHiddenColumns(stored)
        guard canonical != TaskTableColumnID.filename else { return hidden }
        if let index = hidden.firstIndex(of: canonical) {
            hidden.remove(at: index)
        } else {
            hidden.append(canonical)
        }
        return hidden
    }
}

/// Presentation decisions for the task table's cells, kept pure so the
/// "not applicable" rules are testable without SwiftUI.
enum TaskTableCellPresentation {
    enum StatusProgressMode: Equatable {
        /// Progress bar + percent; `showsStatusText` adds the status title
        /// when the stage is not plain downloading.
        case progress(showsStatusText: Bool)
        /// Terminal or idle: status label only.
        case label
    }

    static func statusProgressMode(status: AppTaskStatus) -> StatusProgressMode {
        switch status {
        case .running:
            .progress(showsStatusText: false)
        case .probing, .pausing, .verifying:
            .progress(showsStatusText: true)
        default:
            .label
        }
    }

    /// Net transfer time, or "—" when the row never transferred (failed
    /// before start, queued, legacy rows without any recorded duration).
    static func durationText(_ displayDuration: TimeInterval) -> String {
        guard displayDuration.isFinite, displayDuration > 0 else { return "—" }
        return DisplayFormatting.duration(displayDuration)
    }

    /// Size, or "—" when no size applies: an unknown total on a row that is
    /// not transferring, or a zero total on a row that never completed. A
    /// transferring row with an unknown total keeps saying "unknown".
    static func sizeText(totalBytes: Int64?, status: AppTaskStatus) -> String {
        guard let totalBytes else {
            return status.isActive ? DisplayFormatting.byteCount(nil) : "—"
        }
        if totalBytes <= 0, status != .completed { return "—" }
        return DisplayFormatting.byteCount(totalBytes)
    }
}

/// Which rows can hand their file to Finder (drag-out) or Quick Look.
enum TaskFileAccessPolicy {
    /// The destination file URL of a completed task whose file still exists;
    /// nil for every other row. Redaction never applies: the real file is
    /// delivered, only its displayed name is hidden.
    static func availableFileURL(
        for task: AppTask,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL? {
        guard task.status == .completed, !task.fileMissing, fileExists(task.destinationPath)
        else { return nil }
        return URL(fileURLWithPath: task.destinationPath)
    }

    enum SpaceAction: Equatable {
        case togglePauseResume
        case quickLook
        case none
    }

    /// Space keeps its pause/resume meaning whenever the selection contains
    /// anything pausable or resumable; only an otherwise inert selection
    /// with previewable files opens Quick Look.
    static func spaceAction(
        for tasks: [AppTask],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> SpaceAction {
        let controllable: Set<AppTaskStatus> = [
            .queued, .probing, .running, .verifying, .paused, .failed, .needsRestart, .storageError,
        ]
        if tasks.contains(where: { controllable.contains($0.status) && !$0.isCLIManaged }) {
            return .togglePauseResume
        }
        if tasks.contains(where: { availableFileURL(for: $0, fileExists: fileExists) != nil }) {
            return .quickLook
        }
        return tasks.isEmpty ? .none : .togglePauseResume
    }
}

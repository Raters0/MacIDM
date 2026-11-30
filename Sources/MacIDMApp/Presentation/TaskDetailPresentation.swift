import Foundation

extension AppTaskStatus {
    /// Byte completion is not task success: errors after transfer must not
    /// retain a full success-looking progress bar in the list or inspector.
    var showsTransferProgress: Bool {
        switch self {
        case .queued, .probing, .running, .pausing, .paused, .cancelling, .verifying:
            true
        default:
            false
        }
    }
}

enum TaskLinkPresentation {
    /// Input must already be redacted by AppTask. Never decode or reconstruct
    /// a signed URL just to generate a shorter display label.
    static func summary(_ value: String) -> String {
        guard let components = URLComponents(string: value), let host = components.host else {
            return String(value.prefix(100))
        }
        let path = components.percentEncodedPath
        return host + (path == "/" ? "" : String(path.prefix(80)))
    }
}

/// One stat tile in the detail pane. The view maps `kind` to its label; the
/// value is already formatted with the shared `DisplayFormatting` helpers.
struct TaskDetailStat: Equatable, Identifiable {
    enum Kind: Equatable {
        case speed
        case remaining
        case size
        case received
        case duration
        case averageSpeed
    }

    let kind: Kind
    let value: String

    var id: Kind { kind }
}

/// Which live numbers the detail pane shows as tiles. It only re-presents
/// values the task already carries; it never computes new measurements.
enum TaskDetailStatsPresentation {
    static func stats(for task: AppTask) -> [TaskDetailStat] {
        let size = TaskDetailStat(
            kind: .size,
            value: DisplayFormatting.byteCount(task.totalBytes ?? task.receivedBytes)
        )
        switch task.status {
        case .running:
            return [
                TaskDetailStat(kind: .speed, value: DisplayFormatting.speed(task.bytesPerSecond)),
                TaskDetailStat(kind: .remaining, value: DisplayFormatting.duration(remainingSeconds(task))),
                size,
            ]
        case .completed:
            var stats = [size]
            if task.displayDuration > 0 {
                stats.append(TaskDetailStat(kind: .duration, value: DisplayFormatting.duration(task.displayDuration)))
            }
            if let average = task.averageSpeed, average > 0 {
                stats.append(TaskDetailStat(kind: .averageSpeed, value: DisplayFormatting.speed(average)))
            }
            return stats
        default:
            guard task.receivedBytes > 0, let total = task.totalBytes, total != task.receivedBytes else {
                return [size]
            }
            return [TaskDetailStat(kind: .received, value: DisplayFormatting.byteCount(task.receivedBytes)), size]
        }
    }

    /// Same estimate the detail pane has always shown: only when a speed and
    /// a larger known total exist; nil renders as the shared "—".
    static func remainingSeconds(_ task: AppTask) -> TimeInterval? {
        guard task.bytesPerSecond > 0, let total = task.totalBytes, total > task.receivedBytes else { return nil }
        return Double(total - task.receivedBytes) / task.bytesPerSecond
    }
}

import IDMEngine
import SwiftUI

/// Unified family of table cell components for the main task list (AI
/// handover doc §5.4).
///
/// Contains presentation-only leaf views such as SpeedCell, StatusCell, SizeCell,
/// DurationCell, ProgressCell, TaskNameCell, StatusLabel, and StatusBarView,
/// keeping the main-window layout decoupled from pure presentation logic.

/// Speed cell driven by the row's live model (see `TaskTableSynchronizer`).
struct SpeedCell: View {
    let task: AppTask
    @ObservedObject var live: TaskLiveModel

    private var transferComplete: Bool {
        live.status == .running
            && (live.totalBytes.map { live.receivedBytes >= $0 && $0 > 0 } ?? false)
    }

    var body: some View {
        let averageSpeed = live.averageSpeed ?? task.averageSpeed
        if live.status == .completed, let avg = averageSpeed, avg > 0 {
            Text(DisplayFormatting.speed(avg))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help("平均速度：\(DisplayFormatting.speed(avg))（仅统计实际传输时间）")
                .accessibilityLabel("平均速度 \(DisplayFormatting.speed(avg))")
        } else if live.status == .verifying {
            Text("校验中…")
                .foregroundStyle(.secondary)
        } else if transferComplete {
            Text("收尾中…")
                .foregroundStyle(.secondary)
        } else if live.status == .running && live.bytesPerSecond == 0 {
            if task.browserSubmissionType == "youtube.extractor" && live.receivedBytes == 0 {
                Text("解析视频中…")
                    .foregroundStyle(.secondary)
            } else {
                Text("连接中…")
                    .foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 3) {
                Text(DisplayFormatting.speed(live.bytesPerSecond))
                    .monospacedDigit()
                if let limit = live.rateLimitKBps, limit > 0 {
                    // Per-task cap marker; the exact value lives in the
                    // tooltip and the row's context menu.
                    Image(systemName: "gauge.with.dots.needle.33percent")
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .help("已限速：\(limit) KB/s")
                        .accessibilityLabel("已限速 \(limit) KB/s")
                }
            }
        }
    }
}

/// Status cell driven by the row's live model.
struct StatusCell: View {
    @ObservedObject var live: TaskLiveModel

    var body: some View {
        HStack(spacing: 4) {
            if live.status == .completed && live.fileMissing {
                // Availability state, not a result: the warning lives here
                // only (the name column stays neutral), as a warning-tinted
                // pill matching `StatusPill` (product-spec §4.0).
                WarningStatusPill(title: "文件已丢失")
                    .help("下载已完成，但原始文件已删除或移动")
            } else {
                StatusLabel(status: live.status)
            }
            if live.fileMissing && live.status != .completed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(WarningColor())
                    .help("原始文件已从下载目录中删除或移动")
            }
            if live.status == .completed, let warning = live.mediaWarning {
                Image(systemName: "speaker.slash.fill")
                    .font(.caption2)
                    .foregroundStyle(WarningColor())
                    .help("\(warning.title)：\(warning.detail)")
            }
        }
    }
}

/// Size cell driven by the row's live model so a total discovered mid-run
/// shows up without reloading the table.
struct SizeCell: View {
    @ObservedObject var live: TaskLiveModel

    var body: some View {
        Text(TaskTableCellPresentation.sizeText(totalBytes: live.totalBytes, status: live.status))
            .monospacedDigit()
    }
}

/// 耗时列：净传输时长（与平均速度同口径），端到端挂钟时长放进 tooltip。
///
/// Values come from the row's live model, which is pushed on every progress
/// flush, so this cell no longer needs a per-second clock: net transfer time
/// only changes when bytes advance, and a paused or parsing task must look
/// frozen rather than tick.
struct DurationCell: View {
    let task: AppTask
    @ObservedObject var live: TaskLiveModel

    /// "—" for rows that never transferred instead of a misleading 00:00.
    private var netText: String {
        TaskTableCellPresentation.durationText(live.displayDuration)
    }

    /// Both measures stay visible on purpose: the column answer is the transfer
    /// time, while support reports need the end-to-end figure (pauses, queueing,
    /// yt-dlp parsing and remux included).
    private var tooltip: String {
        guard live.displayDuration > 0 else {
            return String(localized: "尚未开始传输")
        }
        guard
            let wall = live.wallClockDuration ?? task.wallClockDuration,
            wall > live.displayDuration
        else {
            return String(localized: "仅统计实际传输时间（已排除排队、暂停、解析与混流）")
        }
        return String(
            localized: "实际传输 \(netText)；端到端 \(DisplayFormatting.duration(wall))（含暂停、解析与混流）"
        )
    }

    var body: some View {
        Text(netText)
            .monospacedDigit()
            .help(tooltip)
            .accessibilityLabel("下载耗时 \(netText)")
    }
}

/// Common full-cell layout contract for every table column. Numeric
/// columns pass `.trailing` so digits line up on the right edge.
struct TableCellLayout: ViewModifier {
    var alignment: Alignment = .leading

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }
}

/// Cached table data snapshot shared with the leaf view.
final class TaskSnapshotBox {
    var rowsSignature: [TaskTableAppearance.RowKey] = []
    var sortSignature: [String] = []
    var snapshot: [AppTask] = []
}

/// Merged 「状态」 column (product-spec §4.1): a progress bar with percent
/// while a transfer is in flight (plus the stage name when it is not plain
/// downloading), the status label alone for terminal and idle states.
struct StatusProgressCell: View {
    @ObservedObject var live: TaskLiveModel

    var body: some View {
        switch TaskTableCellPresentation.statusProgressMode(status: live.status) {
        case .progress(let showsStatusText):
            HStack(spacing: 4) {
                if showsStatusText {
                    Text(live.status.title)
                        .font(.caption)
                        .foregroundStyle(TaskStatusColor(status: live.status, isText: true))
                        .lineLimit(1)
                        .fixedSize()
                }
                ProgressTrackBar(fraction: live.fractionCompleted, height: 4)
                Text(trailingText)
                    .font(.caption)
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            .help(live.status.title)
        case .label:
            StatusCell(live: live)
                .help(labelTooltip)
        }
    }

    private var trailingText: String {
        if (live.totalBytes ?? 0) > 0 {
            return live.fractionCompleted.formatted(.percent.precision(.fractionLength(0)))
        }
        return DisplayFormatting.byteCount(live.receivedBytes)
    }

    /// Paused rows keep their completed share discoverable without a bar.
    private var labelTooltip: String {
        guard live.status == .paused, live.fractionCompleted > 0 else { return live.status.title }
        let percent = live.fractionCompleted.formatted(.percent.precision(.fractionLength(0)))
        return String(localized: "\(live.status.title)，已完成 \(percent)")
    }
}

struct TaskNameCell: View {
    let task: AppTask
    var redacted = false

    var body: some View {
        // A missing file is reported once, in the status column; painting
        // the name red as well doubled the alarm for a non-failure state.
        HStack(spacing: 8) {
            // Static category badge: no thumbnails in table rows (§4.0).
            CategoryBadge(category: task.category, size: .small)
            Text(task.displayName(redacted: redacted))
                .lineLimit(1)
                .monospacedDigit()
                .foregroundStyle(Color.primary)
        }
        .help(redacted ? task.jobID : String(localized: "\(task.filename) · 任务ID: \(task.jobID)"))
    }
}

/// Adaptive warning color: amber normally, soft gold (#FFE0A8) on selected
/// rows. `isText` picks the contrast-safe text token for words; icons keep
/// the bright token.
struct WarningColor: ShapeStyle {
    var isText = false

    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        if #available(macOS 14.0, *), env.backgroundProminence == .increased {
            return AnyShapeStyle(Color(red: 1.0, green: 0.878, blue: 0.659))
        }
        return AnyShapeStyle(isText ? AppTheme.warningText : AppTheme.warning)
    }
}

struct StatusLabel: View {
    let status: AppTaskStatus

    /// Waiting / needs-attention states render as a tinted `StatusPill`
    /// (product-spec §4.0). The rest keep icon plus words, colored
    /// separately: the icon keeps the bright status token, the words use the
    /// contrast-safe text token (completed words drop to secondary so a
    /// finished list is not a wall of green).
    var body: some View {
        if StatusPillPresentation.showsPill(for: status) {
            StatusPill(status: status)
        } else {
            Label {
                Text(status.title)
                    .foregroundStyle(TaskStatusColor(status: status, isText: true))
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(TaskStatusColor(status: status, isText: false))
            }
            .lineLimit(1)
        }
    }

    private var systemImage: String {
        switch status {
        case .completed: "checkmark.circle.fill"
        case .failed, .storageError, .filenameConflict, .needsRestart, .takeoverConflict:
            "exclamationmark.triangle.fill"
        case .takeoverPending: "network"
        case .paused: "pause.circle.fill"
        case .cancelled: "xmark.circle"
        case .queued: "clock"
        case .probing: "antenna.radiowaves.left.and.right"
        default: "arrow.down.circle.fill"
        }
    }
}

/// Warning-tinted capsule for availability states `AppTaskStatus` cannot
/// express (a completed task whose file is gone). Same metrics as
/// `StatusPill`; on a selected row it switches to the same neutral wash.
struct WarningStatusPill: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(WarningPillStyle(isText: true))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(WarningPillStyle(isText: false), in: Capsule())
    }
}

private struct WarningPillStyle: ShapeStyle {
    let isText: Bool

    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        if #available(macOS 14.0, *), env.backgroundProminence == .increased {
            return AnyShapeStyle(isText ? Color.primary : Color.primary.opacity(0.18))
        }
        return AnyShapeStyle(isText ? AppTheme.warningText : AppTheme.warning.opacity(0.12))
    }
}

private struct TaskStatusColor: ShapeStyle {
    let status: AppTaskStatus
    let isText: Bool

    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        if #available(macOS 14.0, *), env.backgroundProminence == .increased {
            return AnyShapeStyle(Color.primary)
        }
        return AnyShapeStyle(
            isText ? AppTheme.statusTextColor(for: status) : AppTheme.statusColor(for: status)
        )
    }
}

struct StatusBarView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(AppTheme.hairline)
                .frame(height: 1)

            // Quiet groups split by short hairlines (product-spec §4.0).
            HStack(spacing: AppTheme.Spacing.md) {
                Text("活动任务 \(model.filteredActiveCount)/\(model.filteredTasks.count)")
                    .help("当前筛选下活动任务数 / 任务总数")
                if model.fileMissingCount > 0 {
                    StatusBarGroupDivider()
                    Label {
                        Text("\(model.fileMissingCount) 个文件已丢失")
                            .foregroundStyle(AppTheme.warningText)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppTheme.warning)
                    }
                }
                if let progress = model.globalProgress {
                    StatusBarGroupDivider()
                    Label(
                        progress.formatted(.percent.precision(.fractionLength(0))),
                        systemImage: "chart.pie"
                    )
                    .help("全部活动任务的加权总进度")
                }
                StatusBarBackgroundActivityLabel(center: model.backgroundActivity)
                Spacer()
                HStack(spacing: 4) {
                    Text("总速度")
                    Text(DisplayFormatting.speed(model.aggregateSpeed))
                        .monospacedDigit()
                }
                .help("当前活动任务的总下载速度")
            }
            .font(AppTheme.Typography.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            // Solid sidebar-layer surface, not the `.bar` material: the
            // material picked up a warm desktop tint in dark mode, and a
            // blur layer under a view that re-renders on every progress
            // flush is wasted work.
            .background(AppTheme.surfaceSidebar)
        }
    }
}

/// Status-bar group for background yt-dlp work: a mini spinner and the same
/// one-line summary as the menu bar row, with every job in the tooltip.
/// Renders nothing (not even its divider) while idle.
private struct StatusBarBackgroundActivityLabel: View {
    @ObservedObject var center: BackgroundActivityCenter

    var body: some View {
        if !center.activities.isEmpty {
            StatusBarGroupDivider()
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityHidden(true)
                Text(BackgroundActivityPresentation.summary(for: center.activities))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .help(BackgroundActivityPresentation.tooltip(for: center.activities))
        }
    }
}

/// Short vertical hairline between status-bar groups.
private struct StatusBarGroupDivider: View {
    var body: some View {
        Rectangle()
            .fill(AppTheme.hairline)
            .frame(width: 1, height: 12)
            .accessibilityHidden(true)
    }
}

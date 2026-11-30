import SwiftUI

/// Presentation rule for task status (product-spec §4.0): states that need
/// attention or are waiting get a tinted pill; a finished or in-flight task
/// stays quiet (completed keeps its green check with secondary words, a
/// transfer shows its progress bar), so a list of finished downloads is not
/// a wall of colored chips.
enum StatusPillPresentation {
    static func showsPill(for status: AppTaskStatus) -> Bool {
        switch status {
        case .completed, .running, .probing, .verifying, .pausing, .cancelling:
            false
        default:
            true
        }
    }
}

/// Small capsule with the status title on a 12% wash of the status color.
/// Static: callers pass the status, nothing here observes a model.
struct StatusPill: View {
    let status: AppTaskStatus

    var body: some View {
        Text(status.title)
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(StatusPillText(status: status))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(StatusPillFill(status: status), in: Capsule())
    }
}

/// On an emphasized (selected) table row the tint would vanish into the
/// selection color; use a neutral wash of the row's own foreground instead.
private struct StatusPillFill: ShapeStyle {
    let status: AppTaskStatus

    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        if #available(macOS 14.0, *), env.backgroundProminence == .increased {
            return AnyShapeStyle(Color.primary.opacity(0.18))
        }
        return AnyShapeStyle(AppTheme.statusColor(for: status).opacity(0.12))
    }
}

private struct StatusPillText: ShapeStyle {
    let status: AppTaskStatus

    func resolve(in env: EnvironmentValues) -> some ShapeStyle {
        if #available(macOS 14.0, *), env.backgroundProminence == .increased {
            return AnyShapeStyle(Color.primary)
        }
        return AnyShapeStyle(AppTheme.statusTextColor(for: status))
    }
}

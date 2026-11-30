import SwiftUI

struct DetailColumnView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let task = model.selectedTask {
            TaskDetailView(task: task)
                .environmentObject(model)
                // Distinct identity per task: switching the selection must
                // replace the detail view outright, never animate one task's
                // progress bars into another task's values.
                .id(task.id)
        } else {
            DetailPlaceholderView(
                title: String(localized: "选择一个任务查看详情"),
                systemImage: "sidebar.right",
                description: String(localized: "支持 ⌘/⇧ 多选进行批量操作")
            )
        }
    }
}

/// "No task selected" placeholder in the layered-card language
/// (product-spec §4.0): the symbol in a raised 64 pt circle, a pane title
/// and a secondary description. Static; nothing here animates.
private struct DetailPlaceholderView: View {
    let title: String
    let systemImage: String
    let description: String

    var body: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            Circle()
                .fill(AppTheme.surfaceRaised)
                .frame(width: 64, height: 64)
                .overlay(
                    Image(systemName: systemImage)
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(.secondary)
                )
                .accessibilityHidden(true)
            VStack(spacing: AppTheme.Spacing.xs) {
                Text(title)
                    .font(AppTheme.Typography.title)
                Text(description)
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .padding(AppTheme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

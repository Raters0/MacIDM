import SwiftUI

/// Menu bar panel row for background yt-dlp work (product-spec §4.1): one
/// 28 pt line — small spinner, what is running and on which site, and the
/// elapsed time — on the same raised card as the task rows. It only exists
/// while something runs, so the resting panel keeps its height.
struct MenuBarBackgroundActivityRow: View {
    @ObservedObject var center: BackgroundActivityCenter

    var body: some View {
        if !center.activities.isEmpty {
            HStack(spacing: AppTheme.Spacing.sm) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.8)
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                Text(BackgroundActivityPresentation.summary(for: center.activities))
                    .font(AppTheme.Typography.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                // Once per second, only while the panel shows this row.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(BackgroundActivityPresentation.elapsed(for: center.activities, now: context.date) ?? "")
                        .font(AppTheme.Typography.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(
                AppTheme.surfaceRaised,
                in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
            )
            .help(BackgroundActivityPresentation.tooltip(for: center.activities))
            .accessibilityElement(children: .combine)
        }
    }
}

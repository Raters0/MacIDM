import SwiftUI

/// Live install/update feedback for yt-dlp: stage, a real progress bar and
/// transferred bytes replace the old single "Processing" alert.
struct YTDlpInstallProgressSheet: View {
    @ObservedObject var model: AppModel

    private var progress: YTDlpManager.InstallProgress? {
        model.ytdlpManager.installProgress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
            Text(stageTitle)
                .font(AppTheme.Typography.title)
            // Progress block on a raised card, like the other dialogs'
            // sections.
            VStack(alignment: .leading, spacing: 10) {
                progressContent
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppTheme.surfaceRaised,
                in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
            )
            HStack {
                Spacer()
                Button("后台运行") {
                    model.ytdlpManager.isInstallProgressHidden = true
                }
                .buttonStyle(FlatHoverButtonStyle())
            }
        }
        .padding(AppTheme.Spacing.xl - 2)
        .frame(width: 420)
        .appWindowSurface()
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private var progressContent: some View {
        if let progress, progress.stage == .downloading {
            if let fraction = progress.fraction {
                ProgressView(value: fraction)
                    .tint(AppTheme.accent)
                HStack {
                    Text(
                        "\(DisplayFormatting.byteCount(progress.receivedBytes)) / \(DisplayFormatting.byteCount(progress.totalBytes))"
                    )
                    Spacer()
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                }
                .font(AppTheme.Typography.caption)
                .monospacedDigit()
            } else {
                ProgressView()
                Text("已下载 \(DisplayFormatting.byteCount(progress.receivedBytes))，大小未知")
                    .font(AppTheme.Typography.caption)
                    .monospacedDigit()
            }
            if progress.averageSpeed > 0 {
                Text("速度 \(DisplayFormatting.speed(progress.averageSpeed))")
                    .font(AppTheme.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        } else if let progress, progress.stage == .installing {
            ProgressView()
            Text("下载完成，正在安装并验证……")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
        } else {
            ProgressView()
            Text("正在获取最新版本信息……")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var stageTitle: String {
        switch progress?.stage {
        case .fetchingRelease, nil: String(localized: "正在准备 yt-dlp")
        case .downloading: String(localized: "正在下载 yt-dlp")
        case .installing: String(localized: "正在安装 yt-dlp")
        }
    }
}

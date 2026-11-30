import SwiftUI

/// First-run checklist: install the extension → register the Native Host →
/// connection test → sample download. Every step is skippable; the sheet is
/// always dismissible.
struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var refreshID = 0
    @State private var installMessage: String?
    @State private var sampleStarted = false

    private let installer = NativeHostInstaller()

    private var isBridgeConnected: Bool {
        model.browserBridgeStatus == .connected
    }

    private var hasCompletedDownload: Bool {
        model.tasks.contains { $0.status == .completed }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.lg + 4) {
            header

            VStack(alignment: .leading, spacing: 0) {
                stepRow(
                    title: "安装 Chrome 扩展",
                    systemImage: "puzzlepiece.extension.fill",
                    color: AppTheme.accent,
                    done: isBridgeConnected,
                    detail: extensionDetail,
                    accessory: {
                        HStack(spacing: AppTheme.Spacing.md) {
                            Button("复制扩展目录路径") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(
                                    installer.extensionSourcePath,
                                    forType: .string
                                )
                            }
                            if installer.isChromeInstalled {
                                Button("打开 Chrome") {
                                    installer.openChrome()
                                }
                            }
                        }
                        .font(AppTheme.Typography.caption)
                        .buttonStyle(InlineLinkButtonStyle())
                        .padding(.top, 2)
                    }
                )

                stepDivider

                stepRow(
                    title: "注册 Native Host",
                    systemImage: "link",
                    color: AppTheme.segmentPalette[2],
                    done: installer.isHostRegistered,
                    detail: installer.isHostRegistered ? "已注册到 Chrome" : "让 Chrome 能与 MacIDM 通信",
                    action: {
                        if !installer.isHostRegistered {
                            // Hairline, not filled: 「完成」 is the sheet's
                            // single accent-filled action.
                            Button("一键注册") {
                                do {
                                    try installer.install()
                                    installMessage = String(localized: "注册成功")
                                    refreshID += 1
                                } catch {
                                    installMessage = error.localizedDescription
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                )

                stepDivider

                stepRow(
                    title: "连接测试",
                    systemImage: "bolt.horizontal.fill",
                    color: AppTheme.segmentPalette[1],
                    done: isBridgeConnected,
                    detail: connectionDetail,
                    action: {
                        if !isBridgeConnected, installer.isChromeInstalled {
                            Button("打开 Chrome") {
                                installer.openChrome()
                            }
                            .controlSize(.small)
                        }
                    }
                )

                stepDivider

                stepRow(
                    title: "完成一次示例下载",
                    systemImage: "arrow.down",
                    color: AppTheme.segmentPalette[3],
                    done: hasCompletedDownload,
                    detail: sampleDetail,
                    action: {
                        if !hasCompletedDownload, !sampleStarted {
                            Button("下载示例文件") {
                                sampleStarted = model.startSampleDownload()
                            }
                            .controlSize(.small)
                        }
                    }
                )
            }
            .padding(.horizontal, AppTheme.Spacing.lg)
            .padding(.vertical, AppTheme.Spacing.xs)
            .background(
                AppTheme.surfaceRaised,
                in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
            )

            if let installMessage {
                Text(installMessage)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: AppTheme.Spacing.sm) {
                Spacer()
                Button("跳过") {
                    complete()
                }
                Button("完成") {
                    complete()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(FlatHoverButtonStyle(prominent: true))
            }
        }
        .buttonStyle(FlatHoverButtonStyle())
        .padding(AppTheme.Spacing.xl)
        .frame(width: 560)
        .appWindowSurface()
        .id(refreshID)
    }

    /// Welcoming but restrained: the app icon, a larger semibold title and
    /// one secondary line.
    private var header: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.sm) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            Text("欢迎使用 MacIDM")
                .font(.system(size: 20, weight: .semibold))
                .padding(.top, AppTheme.Spacing.xs)
            Text("四步完成浏览器接管配置，之后 Chrome 的下载会自动交给 MacIDM。")
                .font(AppTheme.Typography.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Hairline between step rows, inset past the step icon.
    private var stepDivider: some View {
        Rectangle()
            .fill(AppTheme.hairline)
            .frame(height: 1)
            .padding(.leading, 26 + AppTheme.Spacing.md)
    }

    private var extensionDetail: LocalizedStringKey {
        if isBridgeConnected {
            return "扩展已连接"
        }
        if !installer.isChromeInstalled {
            return
                "未检测到 Chrome。安装 Chrome 后打开 chrome://extensions → 开启「开发者模式」→「加载已解压的扩展程序」→ 选择本项目的 BrowserExtension/chrome 目录。"
        }
        return "在 Chrome 打开 chrome://extensions → 开启「开发者模式」→「加载已解压的扩展程序」→ 选择本项目的 BrowserExtension/chrome 目录。"
    }

    private var connectionDetail: LocalizedStringKey {
        if isBridgeConnected {
            return "扩展已连接，桥接工作正常"
        }
        return "当前状态：\(model.browserBridgeStatus.title)。完成前两步后打开 Chrome，连接会自动建立。"
    }

    private var sampleDetail: LocalizedStringKey {
        if hasCompletedDownload {
            return "已完成一次下载，整条链路可用"
        }
        if sampleStarted {
            return "示例下载进行中，完成后此步自动标记。"
        }
        return "下载一个小文件，确认从创建到完成的整条链路可用。"
    }

    private func complete() {
        model.settings.hasCompletedOnboarding = true
        dismiss()
    }

    /// One checklist step: a solid rounded-square icon with a white glyph,
    /// the title and detail (plus an optional accessory under the detail),
    /// and on the trailing edge either the 「已完成」 capsule or the step's
    /// action. Call sites pass `action:` / `accessory:` labeled.
    private func stepRow(
        title: LocalizedStringKey,
        systemImage: String,
        color: Color,
        done: Bool,
        detail: LocalizedStringKey,
        @ViewBuilder action: () -> some View = { EmptyView() },
        @ViewBuilder accessory: () -> some View = { EmptyView() }
    ) -> some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.md) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 26, height: 26)
                .background(
                    color,
                    in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius + 1, style: .continuous)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(AppTheme.Typography.sectionTitle)
                Text(detail)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                accessory()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if done {
                doneCapsule
            } else {
                action()
            }
        }
        .padding(.vertical, AppTheme.Spacing.md)
    }

    /// Same shape and wash as the task list's StatusPill, in the success
    /// color.
    private var doneCapsule: some View {
        Text("已完成")
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(AppTheme.successText)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(AppTheme.success.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

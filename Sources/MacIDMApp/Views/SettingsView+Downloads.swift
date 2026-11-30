import AppKit
import IDMEngine
import SwiftUI

extension SettingsView {
    /// Launch-at-login toggle. Unlike a plain `toggleRow`, this one calls
    /// `SMAppService.register/unregister` and surfaces errors inline (e.g.
    /// "app not in /Applications" during development, or the user denied
    /// the system prompt so the state is `.requiresApproval`).
    var launchAtLoginRow: some View {
        let manager = model.launchAtLoginManager
        let isOn = Binding<Bool>(
            get: {
                manager.state == .enabled || manager.state == .requiresApproval
            },
            set: { newValue in
                launchAtLoginError = manager.setEnabled(newValue)
            }
        )
        return settingRow(
            "开机自启动",
            description: launchAtLoginDescription(for: manager.state),
            controlColumnWidth: SettingsMetrics.compactControlColumn
        ) {
            VStack(alignment: .trailing, spacing: 4) {
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .accessibilityLabel("开机自启动")
                    .pointerCursorOnHover()
                if let error = launchAtLoginError {
                    Text(error)
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.dangerText)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    func launchAtLoginDescription(for state: LaunchAtLoginManager.State) -> LocalizedStringKey {
        switch state {
        case .enabled:
            return "登录时自动启动 MacIDM 并常驻菜单栏。"
        case .requiresApproval:
            return "已注册但被系统阻止；请在“系统设置 → 通用 → 登录项”中重新启用。"
        case .disabled:
            return "登录时自动启动 MacIDM 并常驻菜单栏。"
        case .unavailable(let reason):
            return LocalizedStringKey(reason)
        }
    }

    // MARK: - Sections

    var downloadSection: some View {
        // Untitled card: the "下载" page header right above already names it.
        settingsSection("下载", showsTitle: false) {
            settingRow(
                "单个文件的连接数",
                description: "单个文件同时使用的连接数；过高可能被网站限速或拒绝。"
            ) {
                AppNumberStepper(
                    value: $settings.maximumParallelRequests,
                    in: 1...64,
                    unit: "个连接",
                    accessibilityLabel: Text("单个文件的连接数")
                )
            }
            rowDivider
            settingRow("同时下载任务数") {
                AppNumberStepper(
                    value: $settings.simultaneousDownloads,
                    in: 1...10,
                    unit: "个任务",
                    accessibilityLabel: Text("同时下载任务数")
                )
            }
            rowDivider
            settingRow("全局限速") {
                HStack(spacing: 6) {
                    TextField(
                        "不限",
                        value: $settings.speedLimitKBps,
                        format: .number
                    )
                    .frame(width: 80)
                    .textFieldStyle(AppFieldStyle())
                    Text("KB/s（0 为不限）")
                        .foregroundStyle(.secondary)
                }
            }
            rowDivider
            toggleRow("新任务自动开始下载", isOn: $settings.autoStartDownloads)
            rowDivider
            toggleRow(
                "下载时防止电脑休眠",
                description: "有任务正在下载或处理时阻止系统自动休眠；显示器仍可关闭，没有活动任务时不起作用。",
                isOn: $settings.preventSleepDuringTransfers
            )
            rowDivider
            toggleRow(
                "按分类保存到子文件夹",
                description: "新任务会按文件类型保存到 video、audio、document 等子文件夹；不会移动已有文件。",
                isOn: $settings.organizeByCategory
            )
            rowDivider
            settingRow("默认保存位置") {
                HStack {
                    Text(settings.downloadDirectory)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("选择…", action: chooseDirectory)
                }
            }
        } footer: {
            EmptyView()
        }
    }

    var categoryPathsSection: some View {
        settingsSection("分类保存路径") {
            ForEach(DownloadCategory.allCases, id: \.self) { category in
                settingRow(LocalizedStringKey(category.title)) {
                    HStack {
                        Text(
                            settings.categoryPaths[category.rawValue]
                                ?? String(localized: "使用默认")
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                        Button("选择…") {
                            chooseCategoryDirectory(for: category)
                        }
                        if settings.categoryPaths[category.rawValue] != nil {
                            Button("清除") {
                                settings.categoryPaths.removeValue(
                                    forKey: category.rawValue
                                )
                            }
                        }
                    }
                }
                if category != DownloadCategory.allCases.last {
                    rowDivider
                }
            }
        } footer: {
            Text("为特定分类指定独立的保存路径；留空则使用默认位置或子文件夹规则。")
        }
    }

    var notificationSection: some View {
        settingsSection("通知") {
            toggleRow("下载完成时播放提示音", isOn: $settings.notificationSoundsEnabled)
            rowDivider
            settingRow(
                "全部下载完成后",
                description: "全部任务结束后弹出倒计时确认窗，可随时取消；睡眠或关机需要系统授权。",
                controlColumnWidth: SettingsMetrics.mediumControlColumn
            ) {
                AppMenuPicker(
                    selection: $settings.completionAction,
                    options: SystemCompletionAction.allCases,
                    accessibilityLabel: "全部下载完成后",
                    // Fits the longest choice in the current language instead
                    // of a fixed width sized for the English titles.
                    width: AppMenuPicker<SystemCompletionAction>.width(
                        fitting: SystemCompletionAction.allCases.map(\.title))
                ) { $0.title }
            }
        }
    }

    var appearanceSection: some View {
        settingsSection("主题") {
            HStack(spacing: 12) {
                ForEach(AppColorScheme.allCases) { scheme in
                    Button {
                        settings.colorScheme = scheme
                    } label: {
                        VStack(spacing: 12) {
                            Image(systemName: themeSymbol(scheme))
                                .font(.system(size: 26, weight: .light))
                                .frame(height: 44)
                            Text(scheme.title)
                                .font(AppTheme.Typography.body.weight(.medium))
                            Image(systemName: settings.colorScheme == scheme ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(settings.colorScheme == scheme ? AppTheme.accent : Color.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        // Tiles sit inside the raised card, so unselected ones
                        // use the recessed base fill to stay visible; the
                        // selected tile keeps the soft accent selection.
                        .background(
                            settings.colorScheme == scheme ? AppTheme.selectionFill : AppTheme.surfaceBase,
                            in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(scheme.title)
                    .accessibilityAddTraits(settings.colorScheme == scheme ? .isSelected : [])
                }
            }
            .padding(.vertical, 12)
        }
    }

    func themeSymbol(_ scheme: AppColorScheme) -> String {
        switch scheme {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

}

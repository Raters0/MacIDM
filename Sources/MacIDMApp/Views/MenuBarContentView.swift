import AppKit
import SwiftUI

/// Uses the approved monochrome bear artwork instead of a generic download
/// symbol. Marking the bitmap as a template lets macOS tint it correctly on
/// light, dark and tinted menu bars.
struct MenuBarIconLabel: View {
    private static let image: NSImage = {
        guard
            let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
            let image = NSImage(contentsOf: url)
        else {
            return NSImage(
                systemSymbolName: "arrow.down.circle.fill",
                accessibilityDescription: "MacIDM"
            ) ?? NSImage()
        }
        image.isTemplate = true
        image.size = NSSize(width: 21, height: 12)
        return image
    }()

    var body: some View {
        Image(nsImage: Self.image)
            .renderingMode(.template)
            .accessibilityLabel("MacIDM")
    }
}

struct MenuBarContentView: View {
    @EnvironmentObject private var model: AppModel

    /// One dynamic color for both the SwiftUI content and the AppKit window
    /// behind it, so the two can never resolve to different shades. Light
    /// mode is pure white (the content-pane layer of product-spec §4.0) so
    /// the `surfaceRaised` tiles and rows keep their lightness step; an
    /// off-white panel left only a ~1% difference to the raised fill.
    static let surfaceNSColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1)
            : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    }

    private var surfaceColor: Color { Color(nsColor: Self.surfaceNSColor) }

    var body: some View {
        if #available(macOS 15.0, *) {
            panelContent.containerBackground(surfaceColor, for: .window)
        } else {
            panelContent.background(surfaceColor)
        }
    }

    private var panelContent: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            header
            activityOverview
            MenuBarBackgroundActivityRow(center: model.backgroundActivity)
            if !panelTasks.isEmpty {
                panelTasksSection
            }
            actions
            if let latest = availableUpdateVersion {
                updateBanner(latest: latest)
            }
            Divider()
            footer
        }
        .padding(AppTheme.Spacing.lg)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
        // MenuBarExtra can retain its material even when a window container
        // background is supplied. Paint an opaque surface behind the content
        // as well, extending through the hosting view's safe area.
        .background(surfaceColor.ignoresSafeArea())
        .background(MenuBarPanelWindowConfigurator())
    }

    private var availableUpdateVersion: String? {
        if case .updateAvailable(let latest) = model.updateEngine.state { return latest }
        return nil
    }

    private var showsProgressBlock: Bool {
        model.globalProgress != nil && model.activeCount > 0
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("MacIDM")
                    .font(AppTheme.Typography.title)
                Text(activitySummary)
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                chromeStatusBadge
                if model.activeCount > 0 {
                    Text(DisplayFormatting.speed(model.aggregateSpeed))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
        }
    }

    /// Same capsule metrics as `StatusPill` (11 pt medium, 8 × 2 padding)
    /// with a 12% wash of the tone color behind the dot and label.
    private var chromeStatusBadge: some View {
        let tone = Self.bridgeIndicatorTone(for: model.browserBridgeStatus)
        return HStack(spacing: 5) {
            Circle()
                .fill(tone.color)
                .frame(width: 6, height: 6)
            Text(model.browserBridgeStatus.compactTitle)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(tone.color.opacity(0.12), in: Capsule())
        .help("Chrome 接管：\(model.browserBridgeStatus.title)")
    }

    /// Badge dot meaning: green only for a live Chrome connection; a bridge
    /// that is merely listening ("待连接") is neutral, and a stopped or failed
    /// bridge is a warning.
    enum BridgeIndicatorTone: Equatable {
        case connected
        case waiting
        case problem

        var color: Color {
            switch self {
            case .connected: AppTheme.success
            case .waiting: Color.secondary
            case .problem: AppTheme.warning
            }
        }
    }

    nonisolated static func bridgeIndicatorTone(for status: BrowserBridgeStatus) -> BridgeIndicatorTone {
        switch status {
        case .connected: .connected
        case .listening: .waiting
        case .stopped, .failed: .problem
        }
    }

    private var activityOverview: some View {
        VStack(spacing: AppTheme.Spacing.md) {
            // One quiet line instead of three grey tiles: the tiles read
            // heavy and repeated the detail pane's figures. Each count sits
            // inline with its label; short hairlines separate them.
            HStack(spacing: 0) {
                // Text tokens: the bright warning amber fell below even the
                // 3:1 large-text bar on the light panel surface.
                metric(title: "活动", value: model.activeCount, color: AppTheme.accentText)
                metricDivider
                metric(title: "排队", value: queuedCount, color: .secondary)
                metricDivider
                metric(title: "已暂停", value: pausedCount, color: AppTheme.warningText)
            }

            if let progress = model.globalProgress, showsProgressBlock {
                VStack(spacing: 6) {
                    HStack {
                        Text("总进度")
                        Spacer()
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                    }
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)

                    ProgressTrackBar(fraction: progress, height: 5)
                }
            } else {
                Text("当前没有正在下载的任务")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private var panelTasks: [AppTask] {
        Self.tasksForPanel(from: model.tasks)
    }

    static func tasksForPanel(from tasks: [AppTask]) -> [AppTask] {
        let sorted =
            tasks
            .filter { $0.status.isActive || $0.status == .queued }
            .sorted { lhs, rhs in
                if lhs.status.isActive != rhs.status.isActive {
                    return lhs.status.isActive
                }
                return lhs.createdAt > rhs.createdAt
            }
        return Array(sorted.prefix(3))
    }

    private var panelTasksSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(panelTasks) { task in
                MenuBarTaskRow(
                    model: model,
                    task: task,
                    live: model.tableSynchronizer.liveModel(for: task.id),
                    redacted: model.settings.redactFilenames
                )
            }
        }
    }

    private var actions: some View {
        VStack(spacing: AppTheme.Spacing.sm) {
            panelButton("添加下载", systemImage: "plus", tint: AppTheme.accent, prominent: true) {
                model.presentNewDownload(draft: nil)
            }

            HStack(spacing: AppTheme.Spacing.sm) {
                panelButton("暂停全部", systemImage: "pause.fill", tint: AppTheme.warning) {
                    pauseAll()
                }
                .disabled(!canPauseAny)

                panelButton(
                    resumeButtonTitle,
                    systemImage: resumeAction == .retryFailed ? "arrow.clockwise" : "play.fill",
                    tint: AppTheme.success
                ) {
                    performResumeAction()
                }
                .disabled(resumeAction == .unavailable)
            }

            panelButton("打开 MacIDM", systemImage: "macwindow", tint: AppTheme.accent) {
                NotificationCenter.default.post(name: .macIDMRequestMainWindow, object: nil)
            }
        }
    }

    /// New-release banner from the app update check. Only appears when a
    /// check found a newer release; clicking opens Sparkle's update window
    /// (release notes and Install) inside the app.
    private func updateBanner(latest: String) -> some View {
        Button {
            model.updateEngine.checkForUpdates()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.up.circle.fill")
                Text("发现新版本 \(latest)")
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(AppTheme.Typography.caption)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            MenuBarPanelButtonStyle(
                tint: AppTheme.warningText, showsIdleBackground: false, restForeground: AppTheme.warningText
            )
        )
        .help("查看更新内容并安装")
    }

    private var footer: some View {
        HStack(spacing: 8) {
            // No trailing "…": in this narrow footer the menu-style
            // ellipsis read as a truncated label.
            footerButton("设置", systemImage: "gearshape") {
                SettingsWindowPresenter.shared.show(model: model)
            }
            Spacer(minLength: 8)
            footerButton("退出", systemImage: "power") {
                NSApp.terminate(nil)
            }
            .help("退出 MacIDM")
            .keyboardShortcut("q")
        }
        .padding(.top, 2)
    }

    private func footerButton(
        _ title: LocalizedStringKey,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(AppTheme.Typography.caption)
                .padding(.horizontal, 8)
                .frame(height: 24)
        }
        .buttonStyle(
            MenuBarPanelButtonStyle(
                tint: AppTheme.accent, showsIdleBackground: false, restForeground: .secondary
            )
        )
    }

    /// One raised count tile, shaped like `DetailStatTile`: number on top,
    /// caption label below. Zero values stay quiet (secondary, regular
    /// weight) so an idle panel is not three colored zeros; only non-zero
    /// counts carry color and the semibold `statValue` weight.
    private func metric(title: LocalizedStringKey, value: Int, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(value, format: .number)
                .font(.system(size: 15, weight: value == 0 ? .regular : .semibold, design: .rounded))
                .foregroundStyle(value == 0 ? Color.secondary : color)
                .monospacedDigit()
            Text(title)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(width: 1, height: 14)
    }

    private func panelButton(
        _ title: LocalizedStringKey,
        systemImage: String,
        tint: Color,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: 34)
        }
        .buttonStyle(MenuBarPanelButtonStyle(tint: tint, prominent: prominent))
    }

    private var activitySummary: String {
        if model.activeCount > 0 {
            return String(localized: "\(model.activeCount) 个任务正在处理")
        }
        if queuedCount > 0 {
            return String(localized: "\(queuedCount) 个任务等待下载")
        }
        return String(localized: "下载管理器已就绪")
    }

    private var queuedCount: Int {
        model.tasks.count { !$0.isCLIManaged && $0.status == .queued }
    }

    private var pausedCount: Int {
        model.tasks.count { !$0.isCLIManaged && $0.status == .paused }
    }

    private var canPauseAny: Bool {
        model.tasks.contains {
            !$0.isCLIManaged && [.queued, .probing, .running, .verifying].contains($0.status)
        }
    }

    /// What the second bulk button does. It resumes paused tasks whenever
    /// any exist (matching the "已暂停" metric); only when nothing is paused
    /// does it offer to retry failed tasks, and its title says so.
    enum ResumeAction: Equatable {
        case resumePaused
        case retryFailed
        case unavailable
    }

    nonisolated static let retryableStatuses: [AppTaskStatus] = [.failed, .needsRestart, .storageError]

    nonisolated static func resumeAction(for tasks: [AppTask]) -> ResumeAction {
        if tasks.contains(where: { !$0.isCLIManaged && $0.status == .paused }) {
            return .resumePaused
        }
        if tasks.contains(where: { !$0.isCLIManaged && retryableStatuses.contains($0.status) }) {
            return .retryFailed
        }
        return .unavailable
    }

    /// Tasks the action applies to; never mixes paused and failed tasks.
    nonisolated static func taskIDs(for action: ResumeAction, in tasks: [AppTask]) -> [UUID] {
        tasks.compactMap { task in
            guard !task.isCLIManaged else { return nil }
            switch action {
            case .resumePaused: return task.status == .paused ? task.id : nil
            case .retryFailed: return retryableStatuses.contains(task.status) ? task.id : nil
            case .unavailable: return nil
            }
        }
    }

    private var resumeAction: ResumeAction {
        Self.resumeAction(for: model.tasks)
    }

    private var resumeButtonTitle: LocalizedStringKey {
        resumeAction == .retryFailed ? "重试失败任务" : "继续全部"
    }

    private func pauseAll() {
        for task in model.tasks
        where !task.isCLIManaged && [.queued, .probing, .running, .verifying].contains(task.status) {
            model.pause(task.id)
        }
    }

    private func performResumeAction() {
        let tasks = model.tasks
        for id in Self.taskIDs(for: Self.resumeAction(for: tasks), in: tasks) {
            model.resume(id)
        }
    }
}

private struct MenuBarTaskRow: View {
    let model: AppModel
    let task: AppTask
    @ObservedObject var live: TaskLiveModel
    let redacted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: AppTheme.Spacing.sm) {
                CategoryBadge(category: task.category, size: .small)
                Text(task.displayName(redacted: redacted))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !task.isCLIManaged {
                    if [.queued, .probing, .running, .verifying].contains(live.status) {
                        Button {
                            model.pause(task.id)
                        } label: {
                            Image(systemName: "pause.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("暂停")
                    }
                }
            }

            if live.status.showsTransferProgress {
                ProgressTrackBar(fraction: live.fractionCompleted, height: 3)
            }

            HStack {
                if StatusPillPresentation.showsPill(for: live.status) {
                    StatusPill(status: live.status)
                } else {
                    Text(live.status.title)
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(DisplayFormatting.byteCount(live.totalBytes ?? live.receivedBytes))
                    .font(AppTheme.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            // Keep the line height steady when the live status changes.
            .frame(minHeight: Self.statusLineHeight)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, AppTheme.Spacing.sm)
        .background(
            AppTheme.surfaceRaised,
            in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
        )
    }

    /// Height of an 11 pt `StatusPill` (text plus 2 pt vertical padding).
    private static let statusLineHeight: CGFloat = 18
}

private struct MenuBarPanelButtonStyle: ButtonStyle {
    let tint: Color
    var prominent = false
    var showsIdleBackground = true
    /// Rest foreground for quiet controls such as the footer quit button;
    /// nil keeps the standard primary label color.
    var restForeground: Color?

    func makeBody(configuration: Configuration) -> some View {
        MenuBarPanelButtonLabel(
            configuration: configuration, tint: tint, prominent: prominent,
            showsIdleBackground: showsIdleBackground, restForeground: restForeground
        )
    }
}

private struct MenuBarPanelButtonLabel: View {
    let configuration: MenuBarPanelButtonStyle.Configuration
    let tint: Color
    let prominent: Bool
    let showsIdleBackground: Bool
    var restForeground: Color?
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(foregroundColor)
            // Two fixed layers instead of one animated color: the rest fill
            // (opaque `surfaceRaised`) stays put and only the tint wash's
            // opacity animates. Animating straight from the opaque grey to
            // a translucent tint passed through a darker in-between shade,
            // so hover flashed dark before settling.
            .background(
                tint.opacity(washOpacity),
                in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
            )
            .background(
                restFill,
                in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
            )
            // A disabled secondary button drops its fill and keeps only a
            // hairline outline with tertiary words: a washed-out filled
            // button read as broken rather than "not available now".
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                    .strokeBorder(disabledOutline, lineWidth: 1)
            )
            .opacity(prominent && !isEnabled ? 0.45 : 1)
            .contentShape(Rectangle())
            .pointerCursorOnHover(isEnabled: isEnabled)
            .onHover { isHovering = $0 }
            .quickAnimation(value: isHovering)
    }

    private var disabledOutline: Color {
        !isEnabled && !prominent && showsIdleBackground ? Color.primary.opacity(0.12) : Color.clear
    }

    /// Primary: solid tint. Secondary: soft `surfaceRaised` fill with no
    /// outline; hover and press lay a light wash of the tint over it, matching
    /// the tinted hover label. Quiet controls (footer, update banner) have
    /// no rest fill and only show the wash on hover.
    private var restFill: Color {
        if prominent {
            return tint.opacity(configuration.isPressed ? 0.75 : isHovering ? 0.88 : 1)
        }
        return isEnabled && showsIdleBackground ? AppTheme.surfaceRaised : Color.clear
    }

    private var washOpacity: Double {
        guard !prominent, isEnabled else { return 0 }
        if configuration.isPressed { return 0.16 }
        return isHovering ? 0.10 : 0
    }

    private var foregroundColor: Color {
        if prominent { return .white }
        if !isEnabled { return Color.secondary.opacity(0.6) }
        if isHovering { return tint }
        return restForeground ?? .primary
    }
}

/// Under the macOS 26 SDK the MenuBarExtra window paints its own layers
/// outside the hosted content: a glass strip above it and the default white
/// window background below it, framing the panel with two mismatched bands.
/// SwiftUI backgrounds cannot reach those areas, so paint the window itself
/// with the panel surface and hide the system backdrops around the content.
struct MenuBarPanelWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> AttachmentView {
        AttachmentView()
    }

    func updateNSView(_ nsView: AttachmentView, context: Context) {
        if let window = nsView.window { Self.configure(window) }
        nsView.scheduleRefit()
    }

    static func dismantleNSView(_ nsView: AttachmentView, coordinator: ()) {
        nsView.stopObservingWindow()
    }

    final class AttachmentView: NSView {
        private weak var observedWindow: NSWindow?
        private var isRefitScheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObservingWindow()
            guard let window else { return }
            MenuBarPanelWindowConfigurator.configure(window)
            observe(window)
            scheduleRefit()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            scheduleRefit()
        }

        // Read the panel's laid-out size on the next main-queue turn. Keep
        // the refit coalesced while setFrame posts its resize notification.
        func scheduleRefit() {
            guard !isRefitScheduled else { return }
            isRefitScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                defer { self.isRefitScheduled = false }
                guard let window = self.observedWindow, window === self.window else { return }
                self.fitWindowHeightIfNeeded(window)
            }
        }

        func stopObservingWindow() {
            guard let observedWindow else { return }
            let center = NotificationCenter.default
            center.removeObserver(self, name: nil, object: observedWindow)
            center.removeObserver(self, name: NSView.frameDidChangeNotification, object: self)
            self.observedWindow = nil
        }

        @objc private func geometryDidChange(_ notification: Notification) {
            scheduleRefit()
        }

        private func observe(_ window: NSWindow) {
            observedWindow = window
            postsFrameChangedNotifications = true
            let center = NotificationCenter.default
            let refit = #selector(geometryDidChange(_:))
            center.addObserver(self, selector: refit, name: NSView.frameDidChangeNotification, object: self)
            // The same MenuBarExtra window can be reopened or reconfigured
            // by macOS while the SwiftUI content keeps its previous size.
            for name in [
                NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification,
                NSWindow.didChangeBackingPropertiesNotification,
            ] {
                center.addObserver(self, selector: refit, name: name, object: window)
            }
        }

        private func fitWindowHeightIfNeeded(_ window: NSWindow) {
            // This background fills the fixed-size panel. The window's
            // content view can include the extra space in its fitting size.
            let panelSize = frame.size
            let oldFrame = window.frame
            guard window.isVisible, oldFrame.height > 0, panelSize.width > 0, panelSize.height > 0 else { return }
            let current = window.contentRect(forFrameRect: oldFrame).size
            guard abs(current.height - panelSize.height) > 1 else { return }

            var frame = window.frameRect(
                forContentRect: NSRect(origin: .zero, size: NSSize(width: current.width, height: panelSize.height))
            )
            frame.origin = NSPoint(x: oldFrame.minX, y: oldFrame.maxY - frame.height)
            window.setFrame(frame, display: true)
        }
    }

    @MainActor
    static func configure(_ window: NSWindow) {
        window.backgroundColor = MenuBarContentView.surfaceNSColor
        window.titlebarSeparatorStyle = .none
        guard let content = window.contentView, let frameView = content.superview else { return }
        hideBackdrops(in: frameView, keeping: content)
    }

    /// Hides material views that do not host the panel content. A backdrop
    /// that contains the content must stay visible, and the content's own
    /// subtree is never touched.
    @MainActor
    private static func hideBackdrops(in view: NSView, keeping content: NSView) {
        for subview in view.subviews where subview !== content {
            if !content.isDescendant(of: subview), isBackdrop(subview) {
                subview.isHidden = true
            } else {
                hideBackdrops(in: subview, keeping: content)
            }
        }
    }

    @MainActor
    private static func isBackdrop(_ view: NSView) -> Bool {
        view is NSVisualEffectView || String(describing: type(of: view)).contains("GlassEffect")
    }
}

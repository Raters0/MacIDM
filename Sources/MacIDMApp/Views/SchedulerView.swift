import Combine
import SwiftUI

struct SchedulerView: View {
    @ObservedObject var model: AppModel
    @State private var editingQueue: AppQueue?
    @State private var nextEvents: [UUID: AppQueue.ScheduleEvent] = [:]

    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
            header
            completionCard
            queueList
            footer
        }
        .padding(AppTheme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .appWindowSurface()
        .background(LightScrollerConfigurator())
        .buttonStyle(FlatHoverButtonStyle())
        .sheet(item: $editingQueue) { queue in
            QueueSettingsSheet(queue: queue)
                .environmentObject(model)
        }
        .onAppear(perform: refreshNextEvents)
        .onReceive(clock) { _ in refreshNextEvents() }
        .onChange(of: model.queues) { _ in refreshNextEvents() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: AppTheme.Spacing.md) {
            // Solid accent tile with a white glyph, the same icon language
            // as the onboarding step rows.
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 36, height: 36)
                .background(
                    AppTheme.accent,
                    in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("调度器")
                    .font(AppTheme.Typography.title)
                Text("\(model.queues.count + 1) 个队列 · \(runningQueueCount) 个运行中")
                    .font(AppTheme.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            // The window's single prominent action.
            Button("新建队列…", action: createQueue)
                .buttonStyle(FlatHoverButtonStyle(prominent: true))
        }
    }

    private var completionCard: some View {
        FlatSectionCard("全部下载完成后") {
            HStack(alignment: .center, spacing: AppTheme.Spacing.lg) {
                Text("新任务开始时会取消尚未执行的完成动作。")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: AppTheme.Spacing.lg)
                AppMenuPicker(
                    selection: completionAction,
                    options: SystemCompletionAction.allCases,
                    accessibilityLabel: "全部下载完成后",
                    width: AppMenuPicker<SystemCompletionAction>.width(
                        fitting: SystemCompletionAction.allCases.map(\.title))
                ) { $0.title }
            }
        }
    }

    /// Section title over the scrolling queue cards; each queue is its own
    /// raised card (the FlatSectionCard fill without a per-row title).
    private var queueList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("队列")
                .font(AppTheme.Typography.sectionTitle)
            queueCards
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var queueCards: some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.sm) {
                SchedulerQueueRow(
                    model: model,
                    queue: nil,
                    name: model.mainQueueTitle,
                    isPaused: model.settings.mainQueuePaused,
                    concurrency: model.settings.simultaneousDownloads,
                    event: nil,
                    onEdit: nil
                )
                ForEach(model.queues) { queue in
                    SchedulerQueueRow(
                        model: model,
                        queue: queue,
                        name: queue.name,
                        isPaused: queue.isPaused,
                        concurrency: queue.concurrency,
                        event: nextEvents[queue.id],
                        onEdit: { editingQueue = queue }
                    )
                }
            }
            .padding(.vertical, 1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        Label("定时只在 MacIDM 运行且系统唤醒时生效。停止队列会暂停其中的活动任务。", systemImage: "info.circle")
            .font(AppTheme.Typography.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var runningQueueCount: Int {
        (model.settings.mainQueuePaused ? 0 : 1) + model.queues.count { !$0.isPaused }
    }

    private var completionAction: Binding<SystemCompletionAction> {
        Binding(
            get: { model.settings.completionAction },
            set: { model.settings.completionAction = $0 }
        )
    }

    private func refreshNextEvents() {
        let now = Date()
        nextEvents = Dictionary(
            uniqueKeysWithValues: model.queues.compactMap { queue in
                queue.nextScheduleEvent(after: now).map { (queue.id, $0) }
            }
        )
    }

    private func createQueue() {
        guard
            let name = promptForQueueName(
                title: String(localized: "新建队列"),
                message: String(localized: "输入队列名称。队列拥有独立的并发上限与可选的定时调度。")
            )
        else { return }
        _ = model.addQueue(name: name)
    }
}

private struct SchedulerQueueRow: View {
    @ObservedObject var model: AppModel
    let queue: AppQueue?
    let name: String
    let isPaused: Bool
    let concurrency: Int
    let event: AppQueue.ScheduleEvent?
    let onEdit: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Circle()
                .fill(isPaused ? AppTheme.warning : AppTheme.success)
                .frame(width: 8, height: 8)
                .padding(.leading, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(AppTheme.Typography.sectionTitle)
                    .lineLimit(1)
                Text(statusDetail)
                    .font(AppTheme.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            // Fixed columns in every row (main queue included) so the values
            // line up from row to row; the main queue has no schedule and
            // shows a dash instead of dropping the column.
            SchedulerMetric(title: "同时下载", value: "\(concurrency)")
                .frame(width: Column.concurrency, alignment: .leading)

            SchedulerColumn(title: "定时") {
                if let queue {
                    Text(queue.scheduleSummary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if queue.stopOnEmpty {
                        Text("清空后暂停")
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("—")
                        .foregroundStyle(.secondary)
                        .help("主队列不支持定时")
                }
            }
            .frame(width: Column.schedule, alignment: .leading)

            SchedulerColumn(title: "下一次") {
                Text(nextEventText)
                    .monospacedDigit()
                    .foregroundStyle(queue?.scheduleEnabled == true ? Color.primary : Color.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: Column.schedule, alignment: .leading)

            // Inline text actions: the window keeps one prominent button
            // (「新建队列…」), so per-row actions stay quiet links. A fixed,
            // trailing-aligned slot keeps 「开始/停止」 in the same place on
            // rows with and without 「设置…」.
            HStack(spacing: AppTheme.Spacing.md) {
                Button(isPaused ? "开始" : "停止", action: toggleQueue)
                if let onEdit {
                    Button("设置…", action: onEdit)
                }
            }
            .font(AppTheme.Typography.body)
            .buttonStyle(InlineLinkButtonStyle())
            .frame(width: Column.actions, alignment: .trailing)
        }
        .padding(.horizontal, AppTheme.Spacing.lg)
        .padding(.vertical, AppTheme.Spacing.md)
        .background(
            AppTheme.surfaceRaised,
            in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
        )
    }

    private enum Column {
        static let concurrency: CGFloat = 64
        static let schedule: CGFloat = 150
        static let actions: CGFloat = 96
    }

    /// The dot already shows started/stopped; the words say it once and the
    /// counts use the task words the rest of the app uses (下载中 / 排队).
    private var statusDetail: String {
        let queueTasks = model.tasks(inQueue: queue?.id)
        let active = queueTasks.count { $0.status.isActive }
        let queued = queueTasks.count { $0.status == .queued }
        let state = isPaused ? String(localized: "已停止") : String(localized: "已开始")
        return String(localized: "\(state) · 下载中 \(active) · 排队 \(queued)")
    }

    private var nextEventText: String {
        guard let queue, queue.scheduleEnabled else { return "—" }
        guard let event else {
            return queue.scheduleDays == 0
                ? String(localized: "未选择重复日")
                : String(localized: "无计划切换")
        }
        let action =
            event.kind == .start
            ? String(localized: "开始")
            : String(localized: "停止")
        let date = event.date.formatted(
            .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()
        )
        return "\(action) · \(date)"
    }

    private func toggleQueue() {
        if let queue {
            if queue.isPaused {
                model.resumeQueue(queue.id)
            } else {
                model.pauseQueue(queue.id)
            }
        } else {
            model.setMainQueuePaused(!isPaused)
        }
    }
}

private struct SchedulerMetric: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(AppTheme.Typography.body.weight(.medium))
                .monospacedDigit()
        }
    }
}

/// Captioned column cell: small secondary title over body-size content.
private struct SchedulerColumn<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
            content
                .font(AppTheme.Typography.body)
        }
    }
}

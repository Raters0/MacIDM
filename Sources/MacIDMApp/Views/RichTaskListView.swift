import SwiftUI

/// Optional rich-row task list (cover badge, format/size chips, inline
/// pause/resume/cancel/more buttons). The standard table remains the default;
/// users can toggle between table and rich rows from the titlebar view menu.
struct RichTaskListView: View {
    @ObservedObject var model: AppModel
    let synchronizer: TaskTableSynchronizer
    let requestPermanentFileDeletion: (Set<UUID>) -> Void

    var body: some View {
        let rows = model.filteredTasks
        Group {
            if rows.isEmpty {
                EmptyStateView(
                    title: model.tasks.isEmpty
                        ? String(localized: "还没有下载任务")
                        : String(localized: "没有匹配的任务"),
                    systemImage: model.tasks.isEmpty ? "arrow.down.doc" : "magnifyingglass",
                    description: model.tasks.isEmpty
                        ? String(localized: "点击「添加」或拖入下载链接")
                        : String(localized: "更改筛选条件或搜索内容"),
                    actionTitle: model.tasks.isEmpty ? String(localized: "添加下载") : nil,
                    action: { model.presentNewDownload(draft: nil) }
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(rows) { task in
                            RichTaskRowView(
                                model: model,
                                task: task,
                                live: synchronizer.liveModel(for: task.id),
                                isSelected: model.selectedTaskIDs.contains(task.id),
                                redacted: model.settings.redactFilenames,
                                requestPermanentFileDeletion: requestPermanentFileDeletion
                            )
                        }
                    }
                    .padding(12)
                }
                .background(LightScrollerConfigurator())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Same base surface as the task table, so the raised row cards read
        // by lightness in both appearances (product-spec §4.0).
        .background(AppTheme.surfaceBase)
    }
}

private struct RichTaskRowView: View {
    let model: AppModel
    let task: AppTask
    @ObservedObject var live: TaskLiveModel
    let isSelected: Bool
    let redacted: Bool
    let requestPermanentFileDeletion: (Set<UUID>) -> Void
    @Environment(\.undoManager) private var undoManager

    private var formatBadge: String {
        RichTaskRowPresentation.formatBadge(for: task, redacted: redacted)
    }

    private var inlineActions: [RichTaskRowPresentation.InlineAction] {
        RichTaskRowPresentation.inlineActions(
            for: task,
            status: live.status,
            fileMissing: live.fileMissing
        )
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            coverThumbnail

            VStack(alignment: .leading, spacing: 6) {
                Text(task.displayName(redacted: redacted))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    // Missing file is shown once, by the status chip below.
                    .foregroundStyle(Color.primary)
                    .help(
                        redacted
                            ? task.jobID
                            : String(localized: "\(task.filename) · 任务ID: \(task.jobID)")
                    )

                HStack(spacing: 8) {
                    Text(formatBadge)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )

                    Text(DisplayFormatting.byteCount(live.totalBytes ?? live.receivedBytes))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    // Same status presentation as the table: pills for
                    // waiting / attention states, quiet words otherwise.
                    StatusCell(live: live)
                        .font(.caption)

                    if live.status.isActive {
                        SpeedCell(task: task, live: live)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }

                if live.status.showsTransferProgress {
                    HStack(spacing: 8) {
                        ProgressTrackBar(fraction: live.fractionCompleted, height: 4)
                        if (live.totalBytes ?? 0) > 0 || live.status == .completed {
                            Text(
                                live.fractionCompleted.formatted(
                                    .percent.precision(.fractionLength(0))
                                )
                            )
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                        }
                    }
                }
            }

            HStack(spacing: 4) {
                ForEach(inlineActions, id: \.rawValue) { action in
                    inlineButton(for: action)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        // Filled raised card instead of an outlined wireframe; selection is
        // a soft accent fill, no stroke (product-spec §4.0).
        .background(
            isSelected
                ? AppTheme.accent.opacity(0.14)
                : AppTheme.surfaceRaised,
            in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
        )
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .onTapGesture {
            model.selectTasks([task.id])
        }
    }

    /// Category badge shared with the table; the format stays readable in
    /// the chip beside the size.
    private var coverThumbnail: some View {
        CategoryBadge(category: task.category, size: .medium)
    }

    @ViewBuilder
    private func inlineButton(for action: RichTaskRowPresentation.InlineAction) -> some View {
        switch action {
        case .pause:
            RichInlineIconButton(
                title: "暂停",
                systemImage: "pause.fill",
                hoverColor: AppTheme.warning
            ) {
                model.pause(task.id)
            }
        case .resume:
            RichInlineIconButton(
                title: "继续",
                systemImage: "play.fill",
                hoverColor: AppTheme.success
            ) {
                model.resume(task.id)
            }
        case .cancel:
            RichInlineIconButton(
                title: "取消",
                systemImage: "xmark",
                hoverColor: AppTheme.danger
            ) {
                model.cancel(task.id)
            }
        case .revealInFinder:
            RichInlineIconButton(
                title: "在访达中显示",
                systemImage: "folder",
                hoverColor: AppTheme.accent
            ) {
                model.revealInFinder(task.id)
            }
        case .more:
            Menu {
                Button("查看详情") {
                    model.selectTasks([task.id])
                    model.revealDetailColumn()
                }
                if live.status == .completed, !live.fileMissing {
                    Button("打开文件") { model.openFile(task.id) }
                    Button("在访达中显示") { model.revealInFinder(task.id) }
                }
                Button("复制文件路径") { model.copyDestinationPath(task.id) }
                if task.sourcePageURL != nil {
                    Button("打开原网页") { model.openSourcePage(task.id) }
                }
                Button("导出诊断包…") { model.exportDiagnostics(task.id) }
                if task.isRemovableFromApp {
                    Divider()
                    Button("仅删除记录", role: .destructive) {
                        model.removeRecords([task.id], undoManager: undoManager)
                    }
                    Button("移到废纸篓", role: .destructive) {
                        model.removeRecords([task.id], fileRemoval: .moveToTrash, undoManager: undoManager)
                    }
                    .disabled(!model.hasRemovableFiles([task.id]))
                    Button("彻底删除…", role: .destructive) {
                        requestPermanentFileDeletion([task.id])
                    }
                    .disabled(!model.hasRemovableFiles([task.id]))
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
        }
    }
}

private struct RichInlineIconButton: View {
    let title: LocalizedStringKey
    let systemImage: String
    let hoverColor: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovering ? hoverColor : Color.secondary)
                .frame(width: 26, height: 24)
                .contentShape(RoundedRectangle(cornerRadius: AppTheme.cornerRadius))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .pointerCursorOnHover()
        .help(title)
    }
}

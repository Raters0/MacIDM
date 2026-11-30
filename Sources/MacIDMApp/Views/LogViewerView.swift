import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// In-app log viewer that displays the last 500 lines from the AppLogger log
/// file with level and category filtering, export, and clear functionality.
struct LogViewerView: View {
    @State private var logText: String = ""
    @State private var levelFilter: LevelFilter = .all
    @State private var categoryFilter: CategoryFilter = .all
    @State private var searchText: String = ""
    @State private var showingClearConfirmation = false
    /// Keeps the view pinned to the newest entry while logs stream in.
    /// Turning it on jumps to the newest line; scrolling up or selecting
    /// text holds streaming updates until the reader returns to the bottom.
    @State private var autoFollow = true
    /// Bumped by manual refresh and clear so the text view replaces its
    /// content even while the reader is scrolled up or has a selection.
    @State private var refreshCount = 0

    private enum LevelFilter: String, CaseIterable, Hashable {
        case all
        case info
        case warning
        case error

        var title: String {
            switch self {
            case .all: String(localized: "全部")
            case .info: String(localized: "信息")
            case .warning: String(localized: "警告")
            case .error: String(localized: "错误")
            }
        }
    }

    private enum CategoryFilter: String, CaseIterable, Hashable {
        case all
        case download
        case engine
        case bridge
        case browser
        case youtube
        case bilibili
        case ui
        case system

        var title: String {
            switch self {
            case .all: String(localized: "全部")
            case .download: String(localized: "下载")
            case .engine: String(localized: "引擎")
            case .bridge: String(localized: "桥接")
            case .browser: String(localized: "浏览器")
            case .youtube: "YouTube"
            case .bilibili: "Bilibili"
            case .ui: String(localized: "界面")
            case .system: String(localized: "系统")
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            logContent
        }
        .onAppear {
            refreshLog()
        }
        .task {
            // One refresh loop tied to view lifetime. A Timer publisher
            // created inside body is discarded and reconnected on every
            // render, and refreshLog itself re-renders the view.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { break }
                refreshLog()
            }
        }
        .alert("清除日志", isPresented: $showingClearConfirmation) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                AppLogger.shared.clearLog()
                refreshCount += 1
                refreshLog()
            }
        } message: {
            Text("此操作将清空所有日志记录，不可撤销。")
        }
    }

    // MARK: - Filter bar

    /// Compact filter toolbar on the sidebar surface layer, closed by a
    /// hairline structural edge above the recessed log body (product-spec
    /// §4.0: bars sit on the sidebar layer, lists on the base layer).
    private var filterBar: some View {
        HStack(spacing: AppTheme.Spacing.sm) {
            HStack(spacing: 6) {
                Text("级别")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Picker("", selection: $levelFilter) {
                    ForEach(LevelFilter.allCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(width: 96)
                .accessibilityLabel(Text("级别"))
                .pointerCursorOnHover()
            }

            HStack(spacing: 6) {
                Text("分类")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                Picker("", selection: $categoryFilter) {
                    ForEach(CategoryFilter.allCases, id: \.self) { category in
                        Text(category.title).tag(category)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(width: 92)
                .accessibilityLabel(Text("分类"))
                .pointerCursorOnHover()
            }

            logSearchField

            if !searchText.isEmpty {
                Text("\(filteredLines.count) 条")
                    .font(AppTheme.Typography.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Toggle("自动跟随", isOn: $autoFollow)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .font(AppTheme.Typography.caption)
                .pointerCursorOnHover()
                // Never let the row squeeze the auto-follow label into a
                // truncated form: the search field absorbs the width pressure
                // instead.
                .fixedSize()
                .help("开启时跳到最新一条并随日志更新滚动；向上翻阅或选中文字时暂停更新")

            // Icon-only actions: the labeled versions wrapped or truncated
            // once the window width shrank. Tooltips keep the names
            // discoverable without stealing horizontal space. There is no
            // separate jump-to-bottom button: its down arrow read as
            // "download" and did nothing visible while already following;
            // turning 「自动跟随」 on jumps to the newest line instead.
            Button {
                refreshCount += 1
                refreshLog()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .frame(minWidth: 18)
            }
            .help("刷新日志")

            Button {
                exportLog()
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .frame(minWidth: 18)
            }
            .help("导出日志…")

            Button {
                showingClearConfirmation = true
            } label: {
                Image(systemName: "trash")
                    .frame(minWidth: 18)
            }
            .help("清除日志…")
        }
        .buttonStyle(FlatHoverButtonStyle())
        .padding(.horizontal, AppTheme.Spacing.md)
        .padding(.vertical, 6)
        .background(AppTheme.surfaceSidebar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AppTheme.hairline)
                .frame(height: 1)
        }
    }

    /// Mirrors the main window's titlebar search field (same glyph, sizes,
    /// clear button and plain text field) so filtering reads as the same
    /// interaction in both task and log lists. Unlike the titlebar, the
    /// field sits on the tinted sidebar strip, so it keeps a recessed
    /// base-layer fill to stay findable.
    private var logSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField("搜索关键词", text: $searchText)
                .textFieldStyle(.plain)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .pointerCursorOnHover()
                .help("清空搜索")
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 200, height: 26)
        .background(
            AppTheme.surfaceBase,
            in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
        )
        .help("按关键词过滤日志内容（不区分大小写）")
    }

    // MARK: - Log content

    @ViewBuilder
    private var logContent: some View {
        let lines = filteredLines
        Group {
            if lines.isEmpty {
                EmptyStateView(
                    title: String(localized: "暂无日志记录"),
                    systemImage: isFiltering ? "line.3.horizontal.decrease.circle" : "doc.text",
                    description: isFiltering
                        ? String(localized: "更改筛选条件或搜索内容")
                        : String(localized: "新的日志会自动显示在这里")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LogTextView(
                    lines: lines,
                    revision: "\(levelFilter.rawValue)|\(categoryFilter.rawValue)|\(searchText)|\(refreshCount)",
                    followsTail: autoFollow
                )
            }
        }
        .background(AppTheme.surfaceBase)
    }

    private var isFiltering: Bool {
        levelFilter != .all || categoryFilter != .all
            || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Filtering

    private var filteredLines: [String] {
        let allLines =
            logText
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return allLines.filter { line in
            if !keyword.isEmpty,
                !line.localizedCaseInsensitiveContains(keyword)
            {
                return false
            }
            guard let (level, category) = parseLogLine(line) else { return true }
            let levelOK = levelFilter == .all || level == levelFilter.rawValue
            let categoryOK = categoryFilter == .all || category == categoryFilter.rawValue
            return levelOK && categoryOK
        }
    }

    /// Extracts the level and category raw values from a structured log line.
    /// Expected format: `timestamp [level] [category] message`
    private func parseLogLine(_ line: String) -> (level: String, category: String)? {
        let parts = line.split(separator: "]", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        // parts[0] = "timestamp [level", parts[1] = " [category", parts[2] = " message"
        let levelPart = parts[0]
        let categoryPart = parts[1]
        guard let levelBracket = levelPart.lastIndex(of: "[") else { return nil }
        let level = String(levelPart[levelPart.index(after: levelBracket)...])
        let trimmedCategory = categoryPart.trimmingCharacters(in: .whitespaces)
        guard let categoryBracket = trimmedCategory.firstIndex(of: "[") else {
            return nil
        }
        let category = String(trimmedCategory[trimmedCategory.index(after: categoryBracket)...])
        return (level, category)
    }

    // MARK: - Actions

    private func refreshLog() {
        logText = AppLogger.shared.readLog(maxLines: 500)
    }

    private func exportLog() {
        let panel = NSSavePanel()
        panel.title = String(localized: "导出日志")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        panel.nameFieldStringValue = "macidm-\(formatter.string(from: Date())).log"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let content = AppLogger.shared.readFullLog()
        try? content.write(to: url, atomically: true, encoding: .utf8)
    }
}

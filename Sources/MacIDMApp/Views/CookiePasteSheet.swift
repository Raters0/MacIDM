import SwiftUI

/// Manual cookie entry sheet. Opened from the session-expiry alert or the
/// new-download advanced options; stores the pasted Cookie header into
/// `SessionStore` and optionally retries the task that triggered it. The paste
/// is the user's https confirmation: the session is recorded as https-scoped
/// and only ever offered to https downloads of exactly this host.
///
/// Fixed-height sheet: the form scrolls above a pinned footer, so expanding
/// the step-by-step guide never pushes the buttons off-screen (an expanding
/// sheet used to grow past the display with no way to scroll). Everything
/// except the two fields lives inside the collapsed-by-default guide, so the
/// resting sheet stays short.
struct CookiePasteSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var domain: String
    @State private var cookieText = ""
    @State private var errorMessage: String?
    /// The step-by-step guide starts collapsed; the disclosure label itself
    /// carries the one-line fetch recipe.
    @State private var isDetailedGuideExpanded = false
    /// The stored cookie last echoed into the editor. While the field still
    /// equals this echo (or both are empty), later domain changes keep
    /// mirroring that site's stored value; anything the user types stops
    /// the echo.
    @State private var lastEchoedCookie: String?
    /// Task to resume right after a successful paste, when the sheet was
    /// opened from a failure alert.
    private let retryTaskID: UUID?

    init(domain: String, retryTaskID: UUID? = nil) {
        _domain = State(initialValue: domain)
        self.retryTaskID = retryTaskID
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.lg) {
                    Text("粘贴站点 Cookie")
                        .font(AppTheme.Typography.title)

                    FlatSectionCard("站点主机名") {
                        TextField("站点主机名（如 example.com）", text: $domain)
                            .textFieldStyle(AppFieldStyle())
                        // Verbatim: a LocalizedStringKey parses Markdown and would turn
                        // the example domain into a blue link.
                        Text(verbatim: String(localized: "照抄浏览器地址栏里 https:// 后面、第一个 / 之前的部分，例如 www.bilibili.com。"))
                            .font(AppTheme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if let stored = storedSessionForDomain {
                            let updatedTime = stored.updatedAt.formatted(date: .omitted, time: .shortened)
                            Text("该站点已保存过 Cookie（更新于 \(updatedTime)）；粘贴新值并保存即会覆盖。")
                                .font(AppTheme.Typography.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    FlatSectionCard("Cookie 值") {
                        // Recessed base-layer fill so the editor stays
                        // visible inside the raised card; the editor's own
                        // background is hidden so the fill shows through.
                        TextEditor(text: $cookieText)
                            .font(.system(.body, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(AppTheme.Spacing.xs)
                            .frame(minHeight: 130, maxHeight: 200)
                            .background(
                                AppTheme.surfaceBase,
                                in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                            )
                            .accessibilityLabel(Text("Cookie 值"))

                        guideDisclosure

                        if isDetailedGuideExpanded {
                            detailedGuide
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(AppTheme.Typography.body)
                            .foregroundStyle(AppTheme.dangerText)
                    }
                }
                .padding(AppTheme.Spacing.xl - 4)
            }
            .background(LightScrollerConfigurator())

            HStack(spacing: AppTheme.Spacing.sm) {
                Spacer()
                Button("取消") {
                    model.requestDismissCookiePasteSheet()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .buttonStyle(FlatHoverButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(domain.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, AppTheme.Spacing.xl - 4)
            .padding(.vertical, AppTheme.Spacing.md)
            // Pinned bottom action strip: sidebar layer with a hairline top
            // edge, like the new-download footer.
            .background(AppTheme.surfaceSidebar)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(AppTheme.hairline)
                    .frame(height: 1)
            }
        }
        .buttonStyle(FlatHoverButtonStyle())
        .frame(width: 520, height: 480)
        .appWindowSurface()
        .onAppear { echoStoredCookieIfUntouched() }
        .onChange(of: domain) { _ in echoStoredCookieIfUntouched() }
    }

    /// One collapsed line carries the whole fetch recipe; expanding it swaps
    /// the brief path for the click-by-click walkthrough and the scope rules.
    private var guideDisclosure: some View {
        Button {
            isDetailedGuideExpanded.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isDetailedGuideExpanded ? 90 : 0))
                    .quickAnimation(value: isDetailedGuideExpanded)
                Text("如何获取：登录后按 ⌥⌘I → 网络 → ⌘R 刷新 → 点第一行 → 复制 Cookie")
                    .font(AppTheme.Typography.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursorOnHover()
    }

    /// Click-by-click walkthrough behind the disclosure: four short steps in
    /// Chrome's own words (Chinese UI name first, English in brackets), a
    /// fallback for when the first request has no Cookie, and one line on
    /// where the value is used and kept.
    private var detailedGuide: some View {
        VStack(alignment: .leading, spacing: 8) {
            guideStep(
                String(localized: "1. 打开开发者工具"),
                String(localized: "在 Chrome 里登录这个网站，按 ⌥⌘I（或右键页面选「检查」），切到「网络（Network）」。")
            )
            guideStep(
                String(localized: "2. 刷新页面"),
                String(localized: "按 ⌘R 刷新。一定要登录后再刷新，否则请求里没有登录信息。")
            )
            guideStep(
                String(localized: "3. 复制 Cookie"),
                String(
                    localized:
                        "点列表第一行（就是这个网页本身），在「标头（Headers）」里往下找到「Cookie」，复制冒号后面的整段内容，粘贴到上方。"
                )
            )
            guideStep(
                String(localized: "找不到 Cookie？"),
                String(
                    localized:
                        "在筛选栏点「Fetch/XHR」，换一条名字里带 api、user 的请求再找。还是没有的话，改用 Chrome 插件发起下载更省事。"
                )
            )
            Text("保存后只用于这个域名的 https 解析和下载，存放在钥匙串中。")
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppTheme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Recessed inside the raised card, instead of a hairline outline.
        .background(
            AppTheme.surfaceBase,
            in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
        )
    }

    private func guideStep(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(AppTheme.Typography.caption.weight(.semibold))
            Text(detail)
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The stored session covering the domain currently typed (metadata
    /// only: the cookie value itself is not read for this hint).
    private var storedSessionForDomain: StoredSession? {
        guard let key = SessionDomainPolicy.sessionKey(forHost: domain) else { return nil }
        return model.sessionStore.sessions.first { $0.domain == key }
    }

    /// Mirrors the stored cookie of the typed domain into the editor, so
    /// reopening the sheet shows what is actually saved — the field used to
    /// come back empty and read as "my paste vanished". The echo yields to
    /// user input: once the field differs from the last echo it is left
    /// alone, and a stale echo is cleared before it could be saved under a
    /// different domain.
    private func echoStoredCookieIfUntouched() {
        let untouched =
            cookieText == lastEchoedCookie
            || (lastEchoedCookie == nil && cookieText.isEmpty)
        guard let session = storedSessionForDomain else {
            if untouched { cookieText = "" }
            lastEchoedCookie = nil
            return
        }
        let stored = model.sessionStore.cookieHeader(for: session) ?? ""
        if untouched, cookieText != stored {
            cookieText = stored
        }
        lastEchoedCookie = stored
    }

    private func save() {
        let trimmedDomain = domain.trimmingCharacters(in: .whitespaces)
        let trimmedCookie = cookieText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCookie.isEmpty else {
            errorMessage = String(localized: "Cookie 值不能为空。")
            return
        }
        guard trimmedCookie.contains("=") else {
            errorMessage = String(
                localized: "Cookie 格式看起来不正确（应包含 name=value 形式的键值对）。"
            )
            return
        }
        switch model.submitManualCookie(
            domain: trimmedDomain,
            cookie: trimmedCookie,
            userAgent: nil,
            retryTaskID: retryTaskID
        ) {
        case .stored:
            dismiss()
        case .emptyCookie:
            errorMessage = String(localized: "Cookie 值不能为空。")
        case .rejectedScheme:
            errorMessage = String(localized: "站点会话仅用于 https 下载。")
        case .rejectedDomain:
            errorMessage = String(
                localized: "域名无法作为站点会话保存，请填写完整主机名（例如 example.com）。"
            )
        case .secretStorageFailed(let message):
            errorMessage = String(localized: "无法保存到钥匙串：\(message)")
        }
    }
}

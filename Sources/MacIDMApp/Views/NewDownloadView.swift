import AppKit
import IDMEngine
import SwiftUI

struct NewDownloadView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private let initialDraft: DownloadDraft?
    /// Set when the view is hosted in a standalone window instead of a sheet:
    /// SwiftUI's `dismiss` environment only closes sheets, so the window
    /// manager injects its own close action.
    var onClose: (() -> Void)? = nil
    /// Called when the download was successfully created in the model before closing the view.
    var onSubmitSuccess: (() -> Void)? = nil
    /// Fired whenever the form's content height materially changes (options
    /// resolved, disclosure toggled, messages shown), so the hosting window
    /// can re-fit itself up to its ceiling instead of scrolling.
    var onLayoutChange: (() -> Void)? = nil
    /// Reports the form's natural height (scroll content plus footer) so the
    /// window can fit it exactly. Measuring the hosting view from outside
    /// over-estimated the scroll view and left a large blank band above the
    /// footer.
    var onContentHeightChange: ((CGFloat) -> Void)? = nil
    @State private var formContentHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0
    @State private var urlText: String
    @State private var destinationDirectory: String
    @State private var filename: String
    @State private var maximumParallelRequests: Int
    @State private var priority = 0
    @State private var expectedSHA256 = ""
    @State private var startImmediately = true
    @State private var sourceKind: DownloadSourceKind
    @State private var requestContext: DownloadRequestContext?
    @State private var selectedSiteCredentialID: UUID?
    @State private var pageTitle: String?
    @State private var mimeType: String?
    @State private var backend: DownloadBackend
    @State private var pairAudioURL: URL?
    @State private var pairCID: String?
    @State private var categoryOverride: DownloadCategory?
    @State private var saveCategoryPath = false
    @State private var draftEstimatedSize: Int64?
    @State private var draftDuration: Double?
    /// Mirrors `DownloadDraft.sizeProbed`: the browser takeover hands over
    /// the download's real Content-Length, which the card labels as probed.
    @State private var draftSizeProbed = false
    @State private var resolvedOptions: [DownloadMediaOption] = []
    @State private var selectedOptionID: String?
    @State private var isInspectingResources = false
    /// True while a paired-DASH (m4s) candidate's Content-Lengths are being
    /// probed in the background; the media card shows "probing…" meanwhile.
    @State private var isProbingPairSize = false
    @State private var resourceMessage: String?
    @State private var validationMessage: String?
    @State private var isSubmitting = false
    @State private var filenameWasEdited = false
    /// 语义判断服务的仲裁结果（technical-spec §8.1）：高置信采纳后驱动建议
    /// 文件名，提交来源标注为 `.modelJudged`；用户编辑或改地址即作废。
    @State private var semanticDecision: SemanticTitleDecision?
    /// 语义判断服务的执行状态提示（technical-spec §8.1）：执行中 / 已执行
    /// 并采纳 / 已执行但弃权 / 执行失败 / 未执行，常驻确认窗口一行。
    @State private var semanticStatus: SemanticTitleStatus?
    @State private var semanticResolutionStarted = false
    // Monotonic token used to discard stale inspect results: every URL edit
    // bumps this, and an in-flight inspect Task only writes its results back
    // if the generation still matches. Without it, editing the address while
    // a probe is running lets the old URL's results overwrite the new state.
    @State private var inspectGeneration = 0
    @State private var contextLossWarning: String?
    /// Site-login disclosure (Cookie paste, site account) beneath the URL field.
    @State private var isSiteLoginExpanded = false
    /// "高级选项" disclosure in the options card (parallel requests, queue
    /// priority, expected SHA-256). Collapsed by default; expanded on appear
    /// when any of them already holds a non-default value. Not persisted.
    @State private var isAdvancedOptionsExpanded = false
    /// False while a single address is shown in its read-only one-line form
    /// (ResolvedAddressRow); true while the editable field is shown. Drafts
    /// open read-only; a manual entry collapses after its resources resolve.
    @State private var isAddressEditing: Bool
    @FocusState private var isAddressFieldFocused: Bool
    @State private var isCookiePastePresented = false
    /// Local "remember quality" switch for this dialog: initialized from the
    /// stored preference; while on, each pick updates the preference, while
    /// off a pick applies to this download only (the stored preference stays).
    @State private var rememberQuality = false

    /// The host of the URL currently typed, used to prefill the cookie
    /// paste sheet and to show whether a stored session covers the site.
    private var currentURL: URL? {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.host != nil, url.host?.isEmpty == false else {
            return nil
        }
        return url
    }

    private var currentHost: String? {
        currentURL?.host
    }

    private var matchingSiteCredentials: [SiteCredential] {
        guard let currentURL else { return [] }
        return model.siteCredentialStore.credentials.filter { $0.matches(currentURL) }
    }

    /// 「站点账号」 choices: no account first, then every matching credential.
    private var siteCredentialOptions: [UUID?] {
        [nil] + matchingSiteCredentials.map { Optional($0.id) }
    }

    private func siteCredentialTitle(_ id: UUID?) -> String {
        guard let id, let credential = matchingSiteCredentials.first(where: { $0.id == id }) else {
            return String(localized: "不使用账号")
        }
        return "\(credential.username) · \(credential.directoryPath)"
    }

    init(draft: DownloadDraft? = nil) {
        initialDraft = draft
        let defaultDirectory =
            FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path
        let draftURL = draft?.url
        let pathExtension = draftURL?.pathExtension ?? ""
        let outputExtension = Self.outputExtension(
            for: draft?.sourceKind ?? .http,
            pathExtension: pathExtension
        )
        let pathName = draftURL?.deletingPathExtension().lastPathComponent.removingPercentEncoding
            .map { "\($0).\(outputExtension)" }
        let draftHint = draft?.filenameHint?.trimmingCharacters(in: .whitespacesAndNewlines)
        let proposedName: String
        if (draft?.filenameHintSource ?? .urlPath) != .urlPath,
            let hint = draftHint,
            !DownloadNaming.isGenericFilename(hint)
        {
            // Naming trust model (technical spec §8.1): a browser-resolved or
            // title-derived hint is authoritative and leads the proposal; a
            // URL-tail hint never outranks the page title.
            if URL(fileURLWithPath: hint).pathExtension.isEmpty {
                proposedName = hint + "." + outputExtension
            } else {
                proposedName = hint
            }
        } else if let title = draft?.pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
            !title.isEmpty
        {
            if URL(fileURLWithPath: title).pathExtension.isEmpty {
                proposedName = title + "." + outputExtension
            } else {
                proposedName = title
            }
        } else if let hint = draftHint, !DownloadNaming.isGenericFilename(hint) {
            proposedName = hint
        } else {
            proposedName = (pathExtension.isEmpty ? nil : pathName) ?? "download"
        }
        _urlText = State(initialValue: draftURL?.absoluteString ?? "")
        _isAddressEditing = State(initialValue: draftURL == nil)
        _destinationDirectory = State(initialValue: defaultDirectory)
        _filename = State(initialValue: InputValidator.safeFilename(proposedName))
        _maximumParallelRequests = State(initialValue: 8)
        _sourceKind = State(initialValue: draft?.sourceKind ?? .http)
        _requestContext = State(initialValue: draft?.requestContext)
        _pageTitle = State(initialValue: draft?.pageTitle)
        _mimeType = State(initialValue: draft?.mimeType)
        _backend = State(initialValue: draft?.backend ?? .native)
        _pairAudioURL = State(initialValue: draft?.pairAudioURL)
        _pairCID = State(initialValue: draft?.pairCID)
        _draftEstimatedSize = State(initialValue: draft?.estimatedSize)
        _draftDuration = State(initialValue: draft?.duration)
        _draftSizeProbed = State(initialValue: draft?.sizeProbed ?? false)
        // Browser-resolved drafts are adopted synchronously here (not in
        // onAppear) so the hosting window measures the form WITH the resource
        // card and opens at the height that shows everything at once.
        if let draft,
            let adopted = Self.browserResolvedAdoption(for: draft, proposedFilename: proposedName)
        {
            _filename = State(initialValue: adopted.filename)
            _resolvedOptions = State(initialValue: [adopted.option])
            _selectedOptionID = State(initialValue: adopted.option.id)
        }
    }

    // MARK: - Body

    /// Reads a view's laid-out height and forwards the combined form height.
    private func heightReader(_ store: @escaping (CGFloat) -> Void) -> some View {
        GeometryReader { geometry in
            Color.clear
                .onAppear {
                    store(geometry.size.height)
                    reportContentHeight()
                }
                .onChange(of: geometry.size.height) { height in
                    store(height)
                    reportContentHeight()
                }
        }
    }

    private func reportContentHeight() {
        // One runloop tick later so both stored heights are current.
        DispatchQueue.main.async {
            guard formContentHeight > 0, footerHeight > 0 else { return }
            onContentHeightChange?(formContentHeight + footerHeight)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ScrollView keeps the form's ideal height from fighting the
            // hosting window's fixed size: with many media options, the
            // media card and the advanced-options disclosure expanded, the
            // form outgrew the window and crashed AppKit's constraint
            // solver. Scrolling makes the content height unbounded-safe.
            ScrollView {
                // Layered-card layout (product-spec §4.0): a hero card for
                // the resolved resource, then one raised section card
                // (FlatSectionCard) per concern.
                VStack(alignment: .leading, spacing: 20) {
                    if let option = selectedMediaOption {
                        resourceHeroCard(for: option)
                    }
                    addressSection
                    resourceSection
                    optionsSection
                }
                .padding(24)
                .background(heightReader { formContentHeight = $0 })
            }
            .background(LightScrollerConfigurator())
            footer
                .background(heightReader { footerHeight = $0 })
        }
        .frame(minWidth: 620, maxWidth: .infinity)
        // One button language for the whole confirmation surface: flat
        // hairline boxes by default, the prominent accent reserved for the
        // explicitly styled primary actions below.
        .buttonStyle(FlatHoverButtonStyle())
        .onChange(of: resolvedOptions) { _ in onLayoutChange?() }
        .onChange(of: isSiteLoginExpanded) { _ in onLayoutChange?() }
        .onChange(of: isAdvancedOptionsExpanded) { _ in onLayoutChange?() }
        .onChange(of: isAddressEditing) { _ in onLayoutChange?() }
        .onChange(of: validationMessage) { _ in onLayoutChange?() }
        .onChange(of: semanticStatus) { _ in onLayoutChange?() }
        .onAppear {
            if let currentURL {
                selectedSiteCredentialID = model.siteCredentialStore.bestMatch(for: currentURL)?.id
            }
            destinationDirectory = model.settings.downloadDirectory
            maximumParallelRequests = model.settings.maximumParallelRequests
            startImmediately = model.settings.autoStartDownloads
            rememberQuality = model.settings.preferredVideoHeight != nil
            // Never hide a non-default advanced value behind a collapsed
            // disclosure on open (the summary also covers later edits).
            if !advancedOptionsSummary.isEmpty {
                isAdvancedOptionsExpanded = true
            }
            if resolvedOptions.count > 1,
                let preferredID = QualityPreference.preferredOptionID(
                    in: resolvedOptions,
                    preferredHeight: model.settings.preferredVideoHeight
                )
            {
                selectedOptionID = preferredID
                updateSelectionDetails()
            }
            // Browser-resolved drafts were already adopted in init (their
            // metadata rides along from the extension); only bare manual
            // URLs still need a resource inspection here.
            if initialDraft?.url != nil, resolvedOptions.isEmpty, !isInspectingResources {
                inspectResources()
            }
        }
        .interactiveDismissDisabled(isSubmitting)
        .task {
            // 语义仲裁与资源探测互不阻塞：谁后到谁覆盖建议名（守卫见
            // hasUserOrSemanticName），确认窗口始终可立即操作。
            await resolveSemanticTitle()
        }
    }

    // MARK: - Address section

    private var addressSection: some View {
        FlatSectionCard("地址") {
            VStack(alignment: .leading, spacing: 8) {
                // A single address outside editing reads as one line (host +
                // path, query dropped from the display only); multi-line
                // batch input and manual typing keep the editable field.
                if showsResolvedAddressRow {
                    ResolvedAddressRow(
                        address: urlText.trimmingCharacters(in: .whitespacesAndNewlines),
                        isEditDisabled: isSubmitting,
                        onEdit: beginEditingAddress,
                        onLayoutChange: onLayoutChange
                    )
                } else {
                    TextField("地址", text: $urlText, prompt: Text("网页或媒体 URL；可一次粘贴多行链接批量创建"), axis: .vertical)
                        .lineLimit(1...5)
                        .textFieldStyle(ClearInputFieldStyle())
                        .focused($isAddressFieldFocused)
                        .onSubmit {
                            inspectResources()
                        }
                }

                // Site login: manual site-session entry for URLs that need
                // login but were not submitted through the extension. Stored
                // sessions are picked up automatically at start().
                // A custom disclosure instead of DisclosureGroup: on macOS the
                // group's label text is not clickable (only the chevron is),
                // and its indented content never aligns with the label text.
                disclosureButton(title: "站点登录", isExpanded: $isSiteLoginExpanded)
                    .sheet(isPresented: $isCookiePastePresented) {
                        CookiePasteSheet(domain: currentHost ?? "")
                            .environmentObject(model)
                    }
                if isSiteLoginExpanded {
                    siteLoginCard
                }
            }
            // Attached to the section (not the field) so it still fires while
            // the read-only address row replaces the field.
            .onChange(of: urlText) { newValue in
                handleAddressChange(newValue)
            }
        }
    }

    /// Read-only one-line address: only for a single host-bearing address
    /// while the user is not editing it.
    private var showsResolvedAddressRow: Bool {
        !isAddressEditing && currentURL != nil && pastedBatchAddresses == nil
    }

    private func beginEditingAddress() {
        isAddressEditing = true
        Task { @MainActor in
            isAddressFieldFocused = true
        }
    }

    private func handleAddressChange(_ newValue: String) {
        inspectGeneration += 1
        isInspectingResources = false
        isProbingPairSize = false
        resolvedOptions = []
        selectedOptionID = nil
        resourceMessage = nil
        validationMessage = nil
        // Warn the user that editing a URL handed over from
        // the browser extension discards the login context
        // and page title that came with it — without this,
        // a one-character tweak silently drops the cookies/
        // Referer and the download later 403s with no clue.
        if requestContext != nil || pageTitle != nil {
            contextLossWarning = String(
                localized:
                    "修改地址会丢失浏览器带来的登录状态与页面标题，可能导致需要登录的资源下载失败。如需修改，建议在 Chrome 中重新提交。"
            )
        } else {
            contextLossWarning = nil
        }
        sourceKind = .http
        requestContext = nil
        selectedSiteCredentialID = URL(string: newValue.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { model.siteCredentialStore.bestMatch(for: $0)?.id }
        pageTitle = nil
        mimeType = nil
        backend = .native
        pairAudioURL = nil
        pairCID = nil
        semanticDecision = nil
        // 候选标题随草稿作废：状态行改显「未执行」并注明
        // 原因，既不静默也不残留过期结论（§8.1 五态提示）。
        semanticStatus = .notInvoked(
            reason: String(localized: "地址已修改，原候选标题已失效")
        )
        if !filenameWasEdited {
            filename = "download"
        }
        updateFilenameIfAppropriate(from: newValue)
    }

    /// Flat disclosure header shared by the site-login and advanced-options
    /// sections: the whole row is clickable, the chevron rotates, and an
    /// optional summary stays visible while collapsed.
    private func disclosureButton(
        title: LocalizedStringKey, isExpanded: Binding<Bool>, summary: String? = nil
    ) -> some View {
        NewDownloadDisclosureHeader(title: title, isExpanded: isExpanded, summary: summary)
    }

    /// Expanded site-login content in a self-contained inset block. It
    /// sits flush with the label's leading edge (no disclosure indent) so
    /// the block reads as fully left-aligned with the rest of the form.
    /// Two independent ways to sign in, each followed by one plain-language
    /// line on when to use it: a pasted Cookie (sites with a login page) and
    /// a saved account (sites that pop up a username/password dialog, i.e.
    /// HTTP Basic). The account picker only appears when an account matches
    /// this address; otherwise a single choice would be a dead control.
    private var siteLoginCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button("粘贴站点 Cookie…") {
                    isCookiePastePresented = true
                }
                if let url = currentURL, let session = model.sessionStore.lookup(url: url) {
                    let host = url.host ?? ""
                    Text(
                        session.lastAuthFailureAt == nil
                            ? "已有 \(host) 的会话"
                            : "已有 \(host) 的会话（可能已过期）"
                    )
                    .font(.caption)
                    .foregroundStyle(
                        session.lastAuthFailureAt == nil
                            ? Color.secondary : AppTheme.warning)
                }
            }
            siteLoginCaption("网站要登录才能下载时使用。从 Chrome 插件发起的下载会自动带上登录状态，一般不用手动粘贴。")
            Divider()
                .padding(.vertical, 2)
            HStack(spacing: 10) {
                Text("站点账号")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if matchingSiteCredentials.isEmpty {
                    Text("这个网址没有匹配的账号")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    AppMenuPicker(
                        selection: $selectedSiteCredentialID,
                        options: siteCredentialOptions,
                        accessibilityLabel: "站点账号",
                        title: siteCredentialTitle
                    )
                    .disabled(isInspectingResources || isSubmitting)
                }
            }
            .frame(minHeight: AppField.height)
            .onChange(of: selectedSiteCredentialID) { _ in
                if initialDraft == nil, !resolvedOptions.isEmpty, !isInspectingResources {
                    inspectResources()
                }
            }
            siteLoginCaption(
                "只用于打开时会弹出用户名和密码框的网站（如 NAS、公司文件服务器），会按网址自动选好。账号在「设置 → 浏览器与站点」中添加。"
            )
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Inset fill, no stroke: the block sits inside the raised address
        // card, where a second raised layer would vanish (product-spec §4.0).
        .background(
            AppTheme.surfaceBase,
            in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
        )
    }

    // MARK: - Resource section

    private var resourceSection: some View {
        FlatSectionCard("资源") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        inspectResources()
                    } label: {
                        Label(
                            isInspectingResources ? "正在寻找…" : "寻找资源",
                            systemImage: isInspectingResources ? "hourglass" : "magnifyingglass"
                        )
                    }
                    .buttonStyle(FlatHoverButtonStyle(prominent: true))
                    .disabled(
                        isInspectingResources || isSubmitting
                            || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .pointerCursorOnHover(
                        isEnabled: !isInspectingResources && !isSubmitting
                            && !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )

                    if isInspectingResources {
                        ProgressView()
                            .controlSize(.small)
                    }

                    if !resolvedOptions.isEmpty {
                        Text("已找到 \(resolvedOptions.count) 个资源")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                if resolvedOptions.count > 1 {
                    qualityPicker
                }

                if let option = selectedMediaOption {
                    mediaCard(for: option)
                }
            }
        }
    }

    /// Quality picker: a native menu whose rows carry the unified label
    /// (resolution · frame rate · codec · bitrate) plus a second line with
    /// the slots the label grammar excludes (size, segment count). The
    /// current pick shows a checkmark; the footer offers "remember quality"
    /// and, once a preference exists, an explicit forget action.
    private var qualityPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                ForEach(resolvedOptions) { option in
                    Button {
                        selectQualityOption(option)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark")
                                .opacity(option.id == selectedMediaOption?.id ? 1 : 0)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label)
                                Text(
                                    QualityPreference.metadataSlots(for: option)
                                        .joined(separator: " · ")
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Divider()
                Toggle("记住画质选择", isOn: $rememberQuality)
                    .disabled(selectedMediaOption.flatMap(QualityPreference.effectiveHeight(for:)) == nil)
                if let remembered = model.settings.preferredVideoHeight {
                    Button("忘记已记住的画质（\(remembered)p）") {
                        model.settings.preferredVideoHeight = nil
                        rememberQuality = false
                    }
                }
            } label: {
                AppMenuFieldTitle(qualityPickerTitle)
            }
            .modifier(AppMenuFieldChrome())
            .accessibilityLabel(Text("选择画质"))
            .onChange(of: selectedOptionID) { _ in
                updateSelectionDetails()
            }
            .onChange(of: rememberQuality) { remember in
                if remember,
                    let selected = selectedMediaOption,
                    let height = QualityPreference.effectiveHeight(for: selected)
                {
                    model.settings.preferredVideoHeight = height
                }
            }
            if let caption = qualityPreferenceCaption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var qualityPickerTitle: String {
        guard let option = selectedMediaOption else { return String(localized: "选择画质") }
        let detail = QualityPreference.metadataSlots(for: option).first ?? option.filename
        return "\(option.label) · \(detail)"
    }

    /// Preference feedback under the picker: confirms the auto-applied pick,
    /// or marks a manual override as this-download-only.
    private var qualityPreferenceCaption: String? {
        guard let remembered = model.settings.preferredVideoHeight,
            let selected = selectedMediaOption
        else { return nil }
        if QualityPreference.effectiveHeight(for: selected) == remembered {
            return String(localized: "已按记住的画质偏好选择 \(remembered)p。")
        }
        return String(localized: "仅此一次：本次下载不改动记住的 \(remembered)p 偏好。")
    }

    private func selectQualityOption(_ option: DownloadMediaOption) {
        selectedOptionID = option.id
        if rememberQuality, let height = QualityPreference.effectiveHeight(for: option) {
            model.settings.preferredVideoHeight = height
        }
    }

    /// Hero card above the address (product-spec §4.0): category badge,
    /// the file name that will be saved, and size plus source host. Category
    /// and size come from the same helpers as the details row below, so the
    /// two never disagree.
    private func resourceHeroCard(for option: DownloadMediaOption) -> some View {
        let trimmedName = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        return NewDownloadResourceHeroCard(
            category: resourceCategory(for: option),
            filename: trimmedName.isEmpty ? option.filename : trimmedName,
            sizeLabel: resourceSizeLabel(for: option),
            sourceHost: currentHost
        )
    }

    /// Current category: the user's override, else the automatic guess.
    private func resourceCategory(for option: DownloadMediaOption) -> DownloadCategory {
        categoryOverride ?? DownloadCategory(filename: option.filename, mimeType: mimeType)
    }

    /// Size shown for the selected resource, with an "approx." prefix for
    /// estimates and a probing / unknown fallback.
    private func resourceSizeLabel(for option: DownloadMediaOption) -> String {
        let displaySize = option.estimatedSize ?? draftEstimatedSize
        // HLS/DASH sizes can only be estimated from bitrate × duration; the
        // YouTube extractor reports filesize_approx. Always add the "approx."
        // prefix so users never mistake the hint for an exact size; a
        // Content-Length probe result (sizeProbed / totalBytes relayed by the
        // browser takeover) is a real value and displays as-is.
        let isEstimatedSize =
            displaySize != nil && !option.sizeProbed && !draftSizeProbed
            && (option.sourceKind == .hls || option.sourceKind == .dash
                || option.backend == .youtubeExtractor)
        if let displaySize {
            return isEstimatedSize
                ? String(localized: "约 \(DisplayFormatting.byteCount(displaySize))")
                : DisplayFormatting.byteCount(displaySize)
        } else if isProbingPairSize {
            // A paired-DASH probe is in flight: tell the user a size may
            // appear within seconds without any action on their part.
            return String(localized: "探测中…")
        }
        return String(localized: "大小未知")
    }

    /// Details of the selected resource beneath the picker: format tag,
    /// variant label and the metadata slots that belong to the category.
    /// Audio/video show duration and codec; applications show a platform
    /// note; everything else keeps the category name. Missing values are
    /// omitted instead of rendering "unknown" placeholders. The icon and size
    /// live in the hero card at the top, so they are not repeated here.
    private func mediaCard(for option: DownloadMediaOption) -> some View {
        let displayDuration = option.duration ?? draftDuration
        let formatTag = mediaFormatTag(for: option)
        let category = resourceCategory(for: option)
        let secondLine = mediaCardSecondLine(
            category: category, duration: displayDuration, encoding: option.encoding,
            segmentCount: option.segmentCount
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let formatTag {
                    Text(formatTag)
                        .font(AppTheme.Typography.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(option.label)
                    .font(AppTheme.Typography.body)
                    .lineLimit(1)
            }
            if !secondLine.isEmpty {
                HStack(spacing: 8) {
                    ForEach(secondLine.indices, id: \.self) { index in
                        if index > 0 { Text("·") }
                        Text(secondLine[index]).lineLimit(1)
                    }
                }
                .font(AppTheme.Typography.caption)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The category-specific metadata slots beneath the variant label. Duration only
    /// belongs to audio and video — a plain file takeover (zip, pdf, image…)
    /// must never render "unknown duration".
    private func mediaCardSecondLine(
        category: DownloadCategory, duration: Double?, encoding: String?, segmentCount: Int? = nil
    ) -> [String] {
        switch category {
        case .audio, .video:
            var slots: [String] = []
            if let duration { slots.append(String(localized: "时长 \(DisplayFormatting.duration(duration))")) }
            if let encoding, !encoding.isEmpty { slots.append(encoding) }
            if let segmentCount, segmentCount > 0 { slots.append(String(localized: "\(segmentCount) 段")) }
            return slots
        case .application:
            // The platform note derives from the file extension; fall back to
            // the category name when no platform is recognized.
            if let note = platformNote(for: optionExtension) {
                return [note]
            }
            return [category.title]
        default:
            return [category.title]
        }
    }

    /// The extension of the file currently shown in the card, derived from
    /// the editable filename so the platform note follows user renames.
    private var optionExtension: String {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        return ext.isEmpty
            ? (selectedMediaOption?.filename.split(separator: ".").last.map { String($0).lowercased() } ?? "")
            : ext
    }

    private func platformNote(for ext: String) -> String? {
        switch ext {
        case "dmg", "pkg", "app": return String(localized: "macOS 安装包")
        case "exe", "msi": return String(localized: "Windows 程序")
        case "apk", "aab", "xapk": return String(localized: "Android 应用")
        case "deb", "rpm": return String(localized: "Linux 软件包")
        default: return nil
        }
    }

    // MARK: - Options section

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            FlatSectionCard("下载选项") {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 14) {
                        GridRow {
                            fieldLabel("分类")
                            AppMenuPicker(
                                selection: categoryBinding,
                                options: Self.categoryOptions,
                                accessibilityLabel: "分类"
                            ) { category in
                                category?.title ?? String(localized: "自动判断")
                            }
                        }
                        GridRow {
                            fieldLabel("保存至")
                            HStack(spacing: 8) {
                                Text(destinationDirectory)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button("选择…", action: chooseDirectory)
                            }
                        }
                        GridRow {
                            fieldLabel("文件名")
                            TextField("文件名", text: filenameBinding)
                                .textFieldStyle(AppFieldStyle())
                        }
                    }

                    if categoryOverride != nil {
                        Toggle("将此路径用于该分类", isOn: $saveCategoryPath)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .pointerCursorOnHover()
                    }

                    Toggle("立即开始下载", isOn: $startImmediately)
                        .font(.callout)
                        .pointerCursorOnHover()

                    // Rarely changed transfer settings live behind one
                    // disclosure; the collapsed title lists every
                    // non-default value so nothing is hidden silently.
                    disclosureButton(
                        title: "高级选项",
                        isExpanded: $isAdvancedOptionsExpanded,
                        summary: advancedOptionsSummary.isEmpty
                            ? nil : advancedOptionsSummary.joined(separator: " · ")
                    )
                    if isAdvancedOptionsExpanded {
                        advancedOptionsGrid
                    }
                }
            }
        }
    }

    /// Non-default advanced values (parallel requests vs. the settings
    /// default, queue priority, expected SHA-256).
    private var advancedOptionsSummary: [String] {
        NewDownloadPresentation.advancedOptionsSummary(
            expectedSHA256: expectedSHA256,
            priority: priority,
            maximumParallelRequests: maximumParallelRequests,
            defaultParallelRequests: model.settings.maximumParallelRequests
        )
    }

    private var advancedOptionsGrid: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 14) {
            GridRow {
                fieldLabel("最大并行请求数")
                AppNumberStepper(
                    value: $maximumParallelRequests,
                    in: 1...64,
                    accessibilityLabel: Text("最大并行请求数")
                )
            }
            GridRow {
                fieldLabel("队列优先级")
                AppMenuPicker(
                    selection: $priority,
                    options: Self.priorityOptions,
                    accessibilityLabel: "队列优先级",
                    width: AppMenuPicker<Int>.width(fitting: Self.priorityOptions.map(Self.priorityTitle))
                ) { Self.priorityTitle($0) }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            GridRow {
                fieldLabel("预期 SHA-256")
                TextField("预期 SHA-256", text: $expectedSHA256, prompt: Text("可选"))
                    .textFieldStyle(AppFieldStyle())
            }
        }
    }

    private static let priorityOptions = [1, 0, -1]

    private static func priorityTitle(_ priority: Int) -> String {
        switch priority {
        case 1: String(localized: "高")
        case -1: String(localized: "低")
        default: String(localized: "普通")
        }
    }

    // MARK: - Status line

    /// Every status-hint candidate in tie-break order. The semantic-title
    /// state is omitted entirely while the feature is disabled in settings.
    private var statusHints: [NewDownloadPresentation.Hint] {
        var hints: [NewDownloadPresentation.Hint] = []
        if let validationMessage {
            hints.append(
                .init(
                    severity: .error, text: validationMessage,
                    systemImage: "exclamationmark.triangle.fill",
                    offersDirectFallback: fallbackURL != nil
                )
            )
        }
        if let contextLossWarning {
            hints.append(.init(severity: .warning, text: contextLossWarning, systemImage: "exclamationmark.triangle"))
        }
        var semanticHint: NewDownloadPresentation.Hint?
        if model.settings.semanticTitleEnabled, let semanticStatus {
            semanticHint = Self.semanticHint(for: semanticStatus)
        }
        if let semanticHint, semanticHint.severity == .warning {
            hints.append(semanticHint)
        }
        if let resourceMessage {
            hints.append(
                .init(severity: .info, text: resourceMessage, systemImage: "checkmark.circle.fill", isPositive: true)
            )
        }
        if let semanticHint, semanticHint.severity == .info {
            hints.append(semanticHint)
        }
        return hints
    }

    /// 语义判断服务的执行状态（technical-spec §8.1）映射为状态行候选，均不阻塞确认窗口。
    /// 只提示用户关心的结果：执行中、已采纳建议名、执行失败；「已执行但弃权」与「未执行」
    /// 对命名结果没有影响，措辞又偏技术，不占用状态行（返回 nil）。
    private static func semanticHint(for status: SemanticTitleStatus) -> NewDownloadPresentation.Hint? {
        switch status {
        case .running:
            return .init(
                severity: .info, text: String(localized: "语义判断服务执行中…"),
                systemImage: "hourglass", showsProgress: true
            )
        case .adopted(let confidence):
            return .init(
                severity: .info,
                text: String(
                    localized:
                        "语义判断服务已执行：已采纳模型返回的标题（置信度 \(Self.percentText(confidence))）。"
                ),
                systemImage: "sparkles",
                isPositive: true
            )
        case .abstained:
            return nil
        case .failed(let detail):
            return .init(
                severity: .warning,
                text: String(localized: "语义判断服务执行失败（\(detail)），已沿用常规命名。"),
                systemImage: "exclamationmark.triangle.fill"
            )
        case .notInvoked:
            return nil
        }
    }

    /// The single status line, leading the footer's button row. It reserves
    /// a fixed height, so a hint appearing or clearing never shifts the
    /// layout; the highest-severity hint wins and the tooltip lists every current
    /// hint, so a lower-priority one is never lost silently.
    private var statusLine: some View {
        let hints = statusHints
        let primary = NewDownloadPresentation.primaryHint(from: hints)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let primary {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if primary.showsProgress {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: primary.systemImage)
                    }
                    Text(primary.text)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .textSelection(.enabled)
                }
                .font(.callout)
                .foregroundStyle(statusColor(for: primary))
                .help(hints.map(\.text).joined(separator: "\n"))
                Spacer(minLength: 0)
                if primary.offersDirectFallback {
                    Button("按普通文件下载") {
                        useDirectURLFallback()
                    }
                    .disabled(isSubmitting || isInspectingResources)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        // Two callout lines fit in the reserved row, so a wrapping hint
        // never makes the footer taller than the buttons' row.
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
    }

    private func statusColor(for hint: NewDownloadPresentation.Hint) -> Color {
        switch hint.severity {
        case .error: return AppTheme.dangerText
        case .warning: return AppTheme.warningText
        case .info: return hint.isPositive ? AppTheme.successText : Color.secondary
        }
    }

    private static func percentText(_ confidence: Double) -> String {
        "\(Int((confidence * 100).rounded()))%"
    }

    // MARK: - Footer

    /// Fixed footer: the single status line and the action buttons stay
    /// pinned to the window's bottom edge, so the buttons never float
    /// mid-window when the form above is short. The whole footer is one
    /// bottom action strip on the sidebar surface layer with a hairline top
    /// edge (product-spec §4.0). Status and buttons share one row with equal
    /// top and bottom insets, so the buttons sit vertically centered in the
    /// strip; a separate status row above them used to leave an empty band
    /// that pushed the buttons toward the bottom edge.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Structural boundary between the scrolling form and the strip,
            // spanning the dialog's full width.
            Rectangle()
                .fill(AppTheme.hairline)
                .frame(height: 1)

            HStack(alignment: .center, spacing: AppTheme.Spacing.sm) {
                statusLine
                    .padding(.trailing, AppTheme.Spacing.sm)
                // Browser-takeover confirmations offer a secondary text link
                // to hand the paused download back to the browser; the
                // primary "取消" also cancels the browser download.
                if isBrowserTakeoverDraft {
                    Button {
                        handBackToBrowser()
                    } label: {
                        Text("改为浏览器直接下载")
                            .font(.callout)
                    }
                    .buttonStyle(InlineLinkButtonStyle())
                    .disabled(isSubmitting)
                    .opacity(isSubmitting ? 0.45 : 1)
                    .padding(.trailing, AppTheme.Spacing.sm)
                }
                // Quiet secondary: the shared hairline button.
                Button("取消") { cancelConfirmation() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    submit()
                } label: {
                    // The style's 10pt inset plus 4 here: about the
                    // label height, instead of a fixed minimum width that
                    // left wide empty sides around a four-character title.
                    Text(startImmediately ? "开始下载" : "加入列表")
                        .padding(.horizontal, 4)
                }
                .buttonStyle(FlatHoverButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .disabled(isSubmitting || resolvedOptions.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.surfaceSidebar)
    }

    private func fieldLabel(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(width: Self.fieldLabelWidth, alignment: .leading)
    }

    /// One label column for the options grid and the advanced-options grid,
    /// so their fields start at the same x: the widest label in the current
    /// language (callout font).
    private static let fieldLabelWidth: CGFloat = {
        let labels: [String] = [
            String(localized: "分类"), String(localized: "保存至"), String(localized: "文件名"),
            String(localized: "最大并行请求数"), String(localized: "队列优先级"), String(localized: "预期 SHA-256"),
        ]
        let font = NSFont.preferredFont(forTextStyle: .callout)
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return widest.rounded(.up) + 2
    }()

    private func siteLoginCaption(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Actions

    /// Closes the containing presentation: sheet dismiss for the main-window
    /// flow, injected window close for standalone confirmation windows.
    private func closeView() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    /// True when this confirmation was opened by a browser takeover, i.e. there
    /// is a paused browser download whose fate the dismissal decides.
    private var isBrowserTakeoverDraft: Bool {
        initialDraft?.takeoverDraftID != nil
    }

    /// Default dismissal: do not take over AND cancel the paused browser
    /// download, so nothing keeps downloading anywhere.
    private func cancelConfirmation() {
        if isBrowserTakeoverDraft {
            model.rememberInteractiveCancelOutcome(
                cancelBrowser: true, for: initialDraft?.takeoverDraftID
            )
        }
        closeView()
    }

    /// Secondary dismissal: do not take over, but let the browser resume and
    /// finish the download it already started.
    private func handBackToBrowser() {
        model.rememberInteractiveCancelOutcome(
            cancelBrowser: false, for: initialDraft?.takeoverDraftID
        )
        closeView()
    }

    private var selectedMediaOption: DownloadMediaOption? {
        resolvedOptions.first(where: { $0.id == selectedOptionID }) ?? resolvedOptions.first
    }

    /// 「自动判断」first, then every category in declaration order.
    private static let categoryOptions: [DownloadCategory?] =
        [nil] + DownloadCategory.allCases.map { Optional($0) }

    private var categoryBinding: Binding<DownloadCategory?> {
        Binding(
            get: { categoryOverride },
            set: { categoryOverride = $0 }
        )
    }

    private var filenameBinding: Binding<String> {
        Binding(
            get: { filename },
            set: {
                filenameWasEdited = true
                filename = $0
            }
        )
    }

    private var fallbackURL: URL? {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = url.scheme?.lowercased(),
            (scheme == "http" || scheme == "https"),
            url.host != nil
        else { return nil }
        return url
    }

    /// True when a draft already carries enough browser-provided metadata to
    /// skip a second network probe: the browser saw the real response
    /// headers, so re-probing only adds latency. Bare drafts from manual URL
    /// entry, the clipboard and task re-submission carry none of these
    /// signals and still get inspected. HLS/DASH manifests are excluded —
    /// their variant lists genuinely need parsing.
    private static func isBrowserResolvedDraft(_ draft: DownloadDraft) -> Bool {
        if draft.backend == .youtubeExtractor { return true }
        return draft.sourceKind == .http
            && (draft.filenameHint != nil || draft.mimeType != nil || draft.estimatedSize != nil)
    }

    private struct BrowserResolvedAdoption {
        let option: DownloadMediaOption
        let filename: String
    }

    /// Builds the submittable option for a browser-resolved draft without any
    /// network probe: YouTube variants were picked in the page overlay and
    /// direct files were already identified by the browser download itself.
    /// Returns nil for drafts that still need inspection.
    private static func browserResolvedAdoption(
        for draft: DownloadDraft, proposedFilename: String
    ) -> BrowserResolvedAdoption? {
        guard isBrowserResolvedDraft(draft) else { return nil }
        // Only an authoritative hint (browser-resolved download name or a
        // title-derived synthesized name) may replace the init-computed
        // proposal. A URL-tail hint from a sniffed candidate ("407788-1080p
        // .mp4") carries no authority: the page title the user recognized in
        // the sniff panel stays the proposed filename (technical spec §8.1).
        var adoptedFilename = InputValidator.safeFilename(proposedFilename)
        if draft.backend != .youtubeExtractor,
            draft.filenameHintSource != .urlPath,
            let hint = draft.filenameHint?.trimmingCharacters(in: .whitespacesAndNewlines),
            !DownloadNaming.isGenericFilename(hint)
        {
            adoptedFilename = InputValidator.safeFilename(hint)
        }
        // Hints can lack a real extension entirely (GitHub codeload zips are
        // named after the tag, signed blob URLs end in a UUID): prefer the
        // filename a response-content-disposition query parameter carries,
        // then complete the name from the MIME the browser reported.
        let adoptedExt = URL(fileURLWithPath: adoptedFilename).pathExtension.lowercased()
        if !DownloadNaming.isRealFileExtension(adoptedExt) {
            let cdName = DownloadNaming.filenameFromContentDispositionQuery(of: draft.url)
            if let cdName,
                DownloadNaming.isRealFileExtension(URL(fileURLWithPath: cdName).pathExtension.lowercased())
            {
                adoptedFilename = cdName
            } else if let mimeExtension = DownloadNaming.fileExtensionForMIMEType(draft.mimeType) {
                adoptedFilename = InputValidator.safeFilename(adoptedFilename + "." + mimeExtension)
            }
        }
        // Product contract (technical-spec §3.4): YouTube uniformly outputs
        // MP4 in the end; neither the source variant's container nor any other
        // container suffix carried by the title may become the final filename.
        if draft.backend == .youtubeExtractor {
            let stem = URL(fileURLWithPath: adoptedFilename).deletingPathExtension()
                .lastPathComponent
            adoptedFilename = InputValidator.safeFilename(stem + ".mp4")
        }
        let option = DownloadMediaOption(
            url: draft.url,
            sourceKind: draft.sourceKind,
            filename: adoptedFilename,
            label: draft.backend == .youtubeExtractor
                ? draftedYouTubeLabel(for: draft)
                : String(localized: "直链"),
            requestContext: draft.requestContext,
            pairAudioURL: draft.pairAudioURL,
            pairCID: draft.pairCID,
            backend: draft.backend,
            estimatedSize: draft.estimatedSize,
            duration: draft.duration,
            sizeProbed: draft.sizeProbed
        )
        return BrowserResolvedAdoption(
            option: option,
            filename: adoptedFilename
        )
    }

    /// Reads the resolution the user picked in the browser overlay back out
    /// of the "#height=N" fragment so the card can show which variant the
    /// submission refers to.
    private static func draftedYouTubeLabel(for draft: DownloadDraft) -> String {
        if let fragment = draft.url.fragment, fragment.hasPrefix("height="),
            let height = Int(fragment.dropFirst("height=".count)), height > 0
        {
            return String(localized: "YouTube 视频 · \(height)p")
        }
        return String(localized: "YouTube 视频")
    }

    private func useDirectURLFallback() {
        guard let url = fallbackURL else { return }
        let fallbackName: String
        if filenameWasEdited, !filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fallbackName = InputValidator.safeFilename(filename)
        } else {
            let pathName = url.lastPathComponent.removingPercentEncoding
            fallbackName = InputValidator.safeFilename(
                pathName.flatMap { $0.isEmpty ? nil : $0 } ?? "download"
            )
        }
        let option = DownloadMediaOption(
            url: url,
            sourceKind: .http,
            filename: fallbackName,
            label: String(localized: "普通文件")
        )
        resolvedOptions = [option]
        selectedOptionID = option.id
        sourceKind = .http
        if !hasUserOrSemanticName { filename = option.filename }
        validationMessage = nil
        resourceMessage = String(
            localized: "已选择普通文件下载；如果地址实际是网页，下载结果可能是 HTML。"
        )
    }

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: destinationDirectory)
        if panel.runModal() == .OK, let selected = panel.url {
            destinationDirectory = selected.path
        }
    }

    /// 语义标题已采纳时与用户编辑同权：变体切换/重探测/地址编辑不得覆盖它
    /// （technical-spec §8.1；用户编辑仍永远最高优先）。
    private var hasUserOrSemanticName: Bool {
        filenameWasEdited || semanticDecision != nil
    }

    private func resolveSemanticTitle() async {
        guard !semanticResolutionStarted, semanticDecision == nil else { return }
        semanticResolutionStarted = true
        // 未执行同样要给出状态（technical-spec §8.1 五态提示）：无草稿候选、
        // 服务未启用分别注明原因，不再静默无提示。
        guard let draft = initialDraft else {
            semanticStatus = .notInvoked(reason: String(localized: "没有可仲裁的候选标题"))
            return
        }
        guard model.settings.semanticTitleEnabled else {
            semanticStatus = .notInvoked(reason: String(localized: "服务未启用"))
            return
        }
        guard !draft.titleCandidates.isEmpty else {
            semanticStatus = .notInvoked(reason: String(localized: "没有可仲裁的候选标题"))
            return
        }
        let context = SemanticTitleContext(
            cacheKey: draft.url.absoluteString,
            pageHost: draft.url.host,
            pageTitle: draft.pageTitle,
            candidates: draft.titleCandidates
        )
        semanticStatus = .running
        let attempt = await model.semanticTitleService.resolveTitle(context: context)
        // 仲裁期间用户已手改文件名：结果作废，避免覆盖用户输入。
        guard !filenameWasEdited else {
            semanticStatus = .notInvoked(reason: String(localized: "用户已手动命名，仲裁结果未使用"))
            return
        }
        switch attempt.resolution {
        case .adopted:
            guard let decision = attempt.decision else {
                semanticStatus = .abstained
                return
            }
            let outputExtension = Self.outputExtension(
                for: sourceKind,
                pathExtension: URL(fileURLWithPath: decision.title).pathExtension
            )
            var name = decision.title
            if URL(fileURLWithPath: name).pathExtension.isEmpty {
                name = name + "." + outputExtension
            }
            filename = InputValidator.safeFilename(name)
            semanticDecision = decision
            semanticStatus = .adopted(confidence: decision.confidence)
        case .abstained:
            // 模型弃权（none/低置信等）属正常行为：沿用常规命名，状态行说明。
            semanticStatus = .abstained
        case .failed:
            // 服务调用失败（配置/HTTP/网络）：提示一句并可继续手动下载。
            semanticStatus = .failed(attempt.failure ?? String(localized: "未知原因"))
        }
        onLayoutChange?()
    }

    private func updateFilenameIfAppropriate(from value: String) {
        guard !filenameWasEdited,
            DownloadNaming.isGenericFilename(filename),
            let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
            !url.pathExtension.isEmpty,
            !url.lastPathComponent.isEmpty
        else { return }
        let outputExtension = Self.outputExtension(
            for: sourceKind,
            pathExtension: url.pathExtension
        )
        let base =
            url.deletingPathExtension().lastPathComponent.removingPercentEncoding
            ?? url.lastPathComponent
        filename = InputValidator.safeFilename(base + "." + outputExtension)
    }

    private func updateSelectionDetails() {
        guard let selectedOptionID,
            let option = resolvedOptions.first(where: { $0.id == selectedOptionID })
        else { return }
        if !hasUserOrSemanticName {
            filename = option.filename
        }
        sourceKind = option.sourceKind
        backend = option.backend
        if let optionContext = option.requestContext {
            requestContext = optionContext
        }
    }

    private func inspectResources() {
        guard !isInspectingResources, !isSubmitting else { return }
        let enteredURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !enteredURL.isEmpty else { return }

        inspectGeneration += 1
        let generation = inspectGeneration
        resolvedOptions = []
        selectedOptionID = nil
        resourceMessage = nil
        validationMessage = nil
        isInspectingResources = true

        // A paired candidate is already a complete user choice: the video
        // and audio URLs are transient track URLs (Bilibili m4s) or a variant
        // media playlist plus its EXT-X-MEDIA audio rendition (X/HLS).
        // Re-running the generic inspector against them would reject the
        // confirmation sheet before the pair reaches the App — and for HLS it
        // would silently drop the audio track (a media playlist inspects to a
        // single variant without the pair).
        if (sourceKind == .dash || sourceKind == .hls), let pairAudioURL {
            let option = DownloadMediaOption(
                url: URL(string: enteredURL) ?? pairAudioURL,
                sourceKind: sourceKind,
                filename: InputValidator.safeFilename(filename),
                label: sourceKind == .hls
                    ? String(localized: "HLS 音视频")
                    : String(localized: "DASH 音视频"),
                pairAudioURL: pairAudioURL,
                pairCID: pairCID
            )
            resolvedOptions = [option]
            selectedOptionID = option.id
            isInspectingResources = false
            // 资源提示与语义判断状态行并列显示，互不覆盖（§8.1）。
            resourceMessage = String(localized: "已识别音视频，将在下载时自动合并为 MP4。")
            // HLS 的输入是媒体清单：HEAD 只能拿到清单文本大小（几 KB），不是
            // 媒体尺寸。这条提交扩展已随候选上报解析后的估算大小
            // （draft.estimatedSize），直接沿用；DASH m4s 直链仍需探测。
            if sourceKind == .dash {
                probePairSize(videoURL: option.url, audioURL: pairAudioURL, generation: generation)
            } else if let estimated = draftEstimatedSize, estimated > 0 {
                resolvedOptions = [option.withProbedSize(estimated)]
            }
            return
        }

        // Preserve the draft's original hint so re-inspection (Bilibili
        // playurl resolve, HLS parse) names options consistently with what
        // the extension's FAB/popup already showed the user. A manual edit
        // or an adopted semantic title outranks it (technical spec §8.1).
        let filenameHint =
            hasUserOrSemanticName
            ? filename : initialDraft?.filenameHint
        let hintSource: FilenameHintSource =
            filenameWasEdited
            ? .userEdited
            : (semanticDecision != nil
                ? .modelJudged : (initialDraft?.filenameHintSource ?? .urlPath))
        let title = pageTitle
        let context = requestContext
        let credentialID = selectedSiteCredentialID
        let declaredMimeType = mimeType
        Task { @MainActor in
            defer {
                if generation == inspectGeneration {
                    isInspectingResources = false
                }
            }
            do {
                let options = try await model.resolveDownloadOptions(
                    urlString: enteredURL,
                    filenameHint: filenameHint,
                    // A name the user typed outranks every automatic source;
                    // re-inspection must not silently revert it to the title.
                    filenameHintSource: hintSource,
                    sourceKind: sourceKind,
                    requestContext: context,
                    siteCredentialID: credentialID,
                    pageTitle: title,
                    mimeType: declaredMimeType
                )
                // Discard results from a probe for a URL the user has since
                // edited away from — otherwise the old URL's options overwrite
                // the current state and get submitted by mistake.
                guard generation == inspectGeneration else { return }
                guard !options.isEmpty else {
                    throw WebPageMediaDiscoveryError.noCandidates
                }
                resolvedOptions = options
                // A resolved single address switches to its one-line
                // read-only form; "编辑" brings the field back.
                if pastedBatchAddresses == nil {
                    isAddressEditing = false
                }
                // A remembered quality wins over the list order; without a
                // match (or without a preference) the first option stays.
                selectedOptionID =
                    QualityPreference.preferredOptionID(
                        in: options,
                        preferredHeight: model.settings.preferredVideoHeight
                    ) ?? options[0].id
                let selected = options.first(where: { $0.id == selectedOptionID }) ?? options[0]
                sourceKind = selected.sourceKind
                backend = selected.backend
                if let optionContext = selected.requestContext {
                    requestContext = optionContext
                }
                if !hasUserOrSemanticName {
                    filename = selected.filename
                }
                // 单资源不再提示「资源已找到」——按钮行已显示「已找到 N 个资源」，
                // 复述没有信息量；多资源时说明列表是画质/格式变体，需要用户选择。
                if options.count > 1 {
                    resourceMessage = String(localized: "已找到多个资源，请选择要下载的画质或格式。")
                }
            } catch {
                guard generation == inspectGeneration else { return }
                validationMessage = error.localizedDescription
            }
        }
    }

    /// Paired m4s tracks have no manifest to estimate size from, so probe
    /// both Content-Lengths directly and show their sum. Runs entirely in
    /// the background: the user can submit before it finishes, and a probe
    /// failure simply leaves "size unknown" in place. Both tracks must answer —
    /// a video-only sum would understate the final merged file.
    private func probePairSize(videoURL: URL, audioURL: URL, generation: Int) {
        isProbingPairSize = true
        let context = requestContext
        Task { @MainActor in
            async let videoSize = MediaSizeProbe.probe(videoURL, context: context)
            async let audioSize = MediaSizeProbe.probe(audioURL, context: context)
            let (video, audio) = await (videoSize, audioSize)
            // Discard results for a URL the user has since edited away.
            guard generation == inspectGeneration else { return }
            isProbingPairSize = false
            guard let video, let audio else { return }
            guard let index = resolvedOptions.firstIndex(where: { $0.id == selectedOptionID })
            else { return }
            resolvedOptions[index] = resolvedOptions[index].withProbedSize(video + audio)
        }
    }

    /// Addresses split across lines/whitespace. nil means the field holds a
    /// single address (the normal resource-inspection flow); an empty array
    /// means bulk text was pasted but at least one token is not a valid
    /// HTTP(S) URL, so the caller can explain instead of failing opaquely.
    var pastedBatchAddresses: [URL]? {
        let tokens =
            urlText
            .split(whereSeparator: { $0.isNewline || $0 == " " || $0 == "\t" })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard tokens.count > 1 else { return nil }
        var urls: [URL] = []
        var seen = Set<String>()
        for token in tokens {
            guard let url = URL(string: token),
                url.scheme == "http" || url.scheme == "https",
                url.host != nil
            else { return [] }
            // The same link pasted twice is one download, not two.
            if seen.insert(url.absoluteString).inserted { urls.append(url) }
        }
        return urls
    }

    /// Source kind and file name for one batch address. HLS/DASH manifests
    /// must run through the stream pipeline (a plain HTTP download would
    /// save the playlist text) and publish as MP4. Pure, so `nonisolated`:
    /// the view is main-actor isolated, and tests call this synchronously.
    nonisolated static func batchPlan(for url: URL) -> (sourceKind: DownloadSourceKind, filename: String) {
        let rawName = url.lastPathComponent
        let safeName = InputValidator.safeFilename(rawName.isEmpty ? nil : rawName)
        switch url.pathExtension.lowercased() {
        case "m3u8", "m3u":
            return (.hls, DownloadNaming.replacingExtension(of: safeName, with: "mp4"))
        case "mpd":
            return (.dash, DownloadNaming.replacingExtension(of: safeName, with: "mp4"))
        default:
            return (.http, safeName)
        }
    }

    /// Bulk creation for a multi-line paste: every address becomes one task
    /// with the window's current destination, parallelism and start mode.
    /// No per-URL resource inspection or semantic naming — a paste of many
    /// links is a list of direct files, and naming falls back to each URL's
    /// own filename.
    private func submitBatch(_ urls: [URL]) {
        guard !isSubmitting else { return }
        validationMessage = nil
        isSubmitting = true
        let clickDate = Date()
        Task { @MainActor in
            defer { isSubmitting = false }
            for (position, url) in urls.enumerated() {
                let plan = Self.batchPlan(for: url)
                let destination = URL(fileURLWithPath: destinationDirectory, isDirectory: true)
                    .appendingPathComponent(plan.filename)
                do {
                    try model.addDownload(
                        urlString: url.absoluteString,
                        destination: destination,
                        maximumParallelRequests: maximumParallelRequests,
                        expectedSHA256: nil,
                        startImmediately: startImmediately,
                        sourceKind: plan.sourceKind,
                        siteCredentialID: model.siteCredentialStore.bestMatch(for: url)?.id,
                        automaticRename: true,
                        priority: priority,
                        selectionIntent: clickDate
                    )
                } catch {
                    // Keep only the addresses that were not created, so a
                    // second submit cannot duplicate the ones that were.
                    urlText = urls[position...].map(\.absoluteString).joined(separator: "\n")
                    validationMessage = String(
                        localized: "已创建 \(position) 个；「\(plan.filename)」失败：\(error.localizedDescription)。地址栏只保留未创建的链接。"
                    )
                    return
                }
            }
            onSubmitSuccess?()
            closeView()
        }
    }

    private func submit() {
        guard !isSubmitting else { return }
        if let batch = pastedBatchAddresses {
            if batch.isEmpty {
                validationMessage = String(
                    localized: "检测到多行批量地址，但其中至少一行不是有效的 http(s) 链接；请逐行检查后重试。"
                )
                return
            }
            submitBatch(batch)
            return
        }
        guard
            let selectedOption = resolvedOptions.first(where: { $0.id == selectedOptionID })
                ?? resolvedOptions.first
        else {
            validationMessage = String(
                localized: "请先点击“寻找资源”，确认资源后再开始下载。"
            )
            return
        }
        let credentialID: UUID?
        if let selectedSiteCredentialID {
            guard let currentURL,
                let credential = model.siteCredentialStore.credential(id: selectedSiteCredentialID, for: currentURL)
            else {
                validationMessage = SiteCredentialStoreError.credentialUnavailable.localizedDescription
                return
            }
            credentialID =
                currentURL.isSameHTTPOrigin(as: selectedOption.url) && credential.matches(selectedOption.url)
                ? selectedSiteCredentialID : nil
        } else {
            credentialID = nil
        }
        validationMessage = nil
        isSubmitting = true
        let enteredFilename = filename
        let submittedContext = requestContext
        // Captured at click time (not inside the deferred task) so the model
        // can tell whether the user moved their table selection afterwards;
        // a late auto-select must never steal focus back to the new task.
        let clickDate = Date()
        Task { @MainActor in
            defer { isSubmitting = false }
            do {
                let finalFilename =
                    filenameWasEdited || semanticDecision != nil
                    ? enteredFilename : selectedOption.filename
                let safeName = InputValidator.safeFilename(finalFilename)
                guard safeName == finalFilename, !finalFilename.isEmpty else {
                    throw NewDownloadValidationError.invalidFilename
                }
                let destination = URL(fileURLWithPath: destinationDirectory, isDirectory: true)
                    .appendingPathComponent(safeName)
                let preparedTakeover: PreparedInteractiveTakeover?
                if let draftID = initialDraft?.takeoverDraftID {
                    preparedTakeover = try await model.prepareInteractiveTakeover(
                        draftID,
                        request: DownloadRequest(
                            url: selectedOption.url,
                            destination: destination,
                            sourceKind: selectedOption.sourceKind,
                            maximumParallelRequests: maximumParallelRequests,
                            requestContext: submittedContext,
                            backend: selectedOption.backend
                        ),
                        siteCredentialID: credentialID
                    )
                } else {
                    preparedTakeover = nil
                }
                if saveCategoryPath, let category = categoryOverride {
                    model.settings.categoryPaths[category.rawValue] = destinationDirectory
                }
                try model.addDownload(
                    urlString: selectedOption.url.absoluteString,
                    destination: destination,
                    maximumParallelRequests: maximumParallelRequests,
                    expectedSHA256: expectedSHA256,
                    startImmediately: startImmediately,
                    sourceKind: selectedOption.sourceKind,
                    requestContext: submittedContext,
                    siteCredentialID: credentialID,
                    // Conflicting names always get a " (N)" suffix instead of
                    // an error — even when the user edited the filename — so
                    // a submission never fails just because the name is taken.
                    automaticRename: true,
                    pairAudioURL: selectedOption.pairAudioURL,
                    pairCID: selectedOption.pairCID,
                    backend: selectedOption.backend,
                    priority: priority,
                    estimatedSize: selectedOption.estimatedSize ?? draftEstimatedSize,
                    mediaDuration: selectedOption.duration ?? draftDuration,
                    categoryOverride: categoryOverride,
                    mimeType: mimeType,
                    selectionIntent: clickDate,
                    preparedTakeover: preparedTakeover
                )
                onSubmitSuccess?()
                closeView()
            } catch BrowserTakeoverError.resourceUnavailable {
                closeView()
            } catch {
                validationMessage = error.localizedDescription
            }
        }
    }

    private func mediaFormatTag(for option: DownloadMediaOption) -> String? {
        switch option.sourceKind {
        case .hls: return "HLS"
        case .dash: return "DASH"
        case .http:
            if option.backend == .youtubeExtractor { return "MP4" }
            let ext = option.filename.split(separator: ".").last.map(String.init) ?? ""
            // A version-number tail (the "95" of "v0.8.95") is not a format:
            // only a real file extension is shown as the tag; otherwise the
            // tile keeps just the category icon.
            guard DownloadNaming.isRealFileExtension(ext.lowercased()) else { return nil }
            return ext.uppercased()
        }
    }

    /// Ordinary files keep the URL's own extension (AppImage, apk, zip…);
    /// only extension-less addresses fall back to mp4 — that fallback was
    /// originally meant for extension-less media streams. HLS/DASH manifests
    /// are uniformly remuxed to MP4 by the earlier branch. The predicate is
    /// shared with AppModel so domain suffixes (.io, .tv) are not mistaken
    /// for extensions.
    private static func outputExtension(
        for sourceKind: DownloadSourceKind,
        pathExtension: String
    ) -> String {
        let lowered = pathExtension.lowercased()
        if sourceKind == .hls || sourceKind == .dash
            || ["m3u8", "mpd"].contains(lowered)
        {
            return "mp4"
        }
        return DownloadNaming.isRealFileExtension(lowered) ? lowered : "mp4"
    }
}

/// 确认窗口的语义判断执行状态（technical-spec §8.1）：五态各渲染一行，
/// 不阻塞确认；`notInvoked` 携带未执行原因。
private enum SemanticTitleStatus: Equatable {
    case running
    case adopted(confidence: Double)
    case abstained
    case failed(String)
    case notInvoked(reason: String)
}

/// Taller variant of the shared `AppField` look for this window's main
/// inputs (address, file name): same fill and outline as every other field
/// in the app, with roomier padding.
private struct ClearInputFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Built-in modifiers only: this body is not main-actor isolated.
            .background(
                AppField.fill,
                in: RoundedRectangle(cornerRadius: AppField.cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppField.cornerRadius, style: .continuous)
                    .strokeBorder(AppField.stroke, lineWidth: 1)
            )
    }
}

/// Disclosure header for the site-login and advanced-options sections,
/// matching `RowDisclosureGroupStyle`: the whole row is one button with a
/// soft hover fill, a pointer cursor and a chevron that rotates when
/// expanded. The optional summary stays visible while collapsed. Not a
/// DisclosureGroup because the expanded content is laid out by the caller
/// (flush with the label instead of indented).
private struct NewDownloadDisclosureHeader: View {
    let title: LocalizedStringKey
    @Binding var isExpanded: Bool
    var summary: String?
    @State private var isHovering = false

    var body: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: AppTheme.Spacing.sm) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .quickAnimation(value: isExpanded)
                Text(title)
                    .font(AppTheme.Typography.sectionTitle)
                    .foregroundStyle(Color.primary)
                if let summary, !isExpanded {
                    Text(summary)
                        .font(AppTheme.Typography.caption)
                        .foregroundStyle(AppTheme.accentText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AppTheme.Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(
                Color.primary.opacity(isHovering ? 0.05 : 0),
                in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
            )
            .quickAnimation(value: isHovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Keep the title aligned with the content around it; the hover fill
        // extends into the card's padding instead.
        .padding(.horizontal, -AppTheme.Spacing.sm)
        .onHover { isHovering = $0 }
        .pointerCursorOnHover()
        .accessibilityValue(isExpanded ? Text("已展开") : Text("已折叠"))
    }
}

private enum NewDownloadValidationError: LocalizedError {
    case invalidFilename

    var errorDescription: String? {
        String(localized: "文件名不能为空，且不能包含路径或控制字符。")
    }
}

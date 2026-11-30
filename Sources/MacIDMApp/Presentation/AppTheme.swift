import AppKit
import ObjectiveC
import SwiftUI

/// Swaps the cursor to a pointing hand while hovering an interactive
/// element. macOS keeps the arrow over SwiftUI buttons by default, which
/// made the flat hover styling read as decorative rather than clickable.
struct PointerCursorOnHover: ViewModifier {
    let isEnabled: Bool
    @Environment(\.isEnabled) private var environmentIsEnabled
    @State private var isPointerInside = false

    private var shouldShowPointer: Bool {
        isEnabled && environmentIsEnabled
    }

    func body(content: Content) -> some View {
        content
            // `onHover` only reports enter/exit. A control can rebuild while
            // the pointer remains inside it (notably when the appearance
            // segmented picker changes the whole window's color scheme), so
            // the replacement view never receives a fresh enter event.
            // Continuous hover reasserts the correct cursor on pointer moves
            // and after native controls reset their cursor during a click.
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    if !isPointerInside { isPointerInside = true }
                    updateCursor(shouldPoint: shouldShowPointer)
                case .ended:
                    isPointerInside = false
                    updateCursor(shouldPoint: false)
                }
            }
            .onChange(of: shouldShowPointer) { enabled in
                if isPointerInside { updateCursor(shouldPoint: enabled) }
            }
            .onDisappear {
                if isPointerInside { updateCursor(shouldPoint: false) }
            }
    }

    private func updateCursor(shouldPoint: Bool) {
        // Do not use the global NSCursor push/pop stack here. SwiftUI may
        // discard and recreate a hovered modifier during a state change,
        // leaving the old view unable to balance its push. `set()` is
        // idempotent and describes the cursor required by the current event.
        (shouldPoint ? NSCursor.pointingHand : NSCursor.arrow).set()
    }
}

extension View {
    func pointerCursorOnHover(isEnabled: Bool = true) -> some View {
        modifier(PointerCursorOnHover(isEnabled: isEnabled))
    }
}

/// macOS 26+ draws window chrome out of glass materials: a window built
/// with the newer SDK no longer gets the legacy opaque white surface but a
/// translucent grey one, which broke the flat light-mode look (grey app
/// background under white cards). Paint an explicit surface under the
/// whole window content — pure white in light mode, the system material
/// in dark — so cards and hairlines keep their contrast regardless of the
/// system's default window material.
struct AppWindowSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background(
            colorScheme == .dark
                ? Color(nsColor: .windowBackgroundColor)
                : Color.white
        )
    }
}

extension View {
    func appWindowSurface() -> some View { modifier(AppWindowSurface()) }
}

/// macOS 26/27 SDK 下详情列 ScrollView 的内容延伸到统一 toolbar 之下，
/// 顶部区段（标题/总进度）被遮挡且滚不出来；给滚动内容显式顶部边距。
/// 旧 SDK 无 contentMargins 行为，保持原样。
struct ScrollTopMargin: ViewModifier {
    var top: CGFloat = 24

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.contentMargins(.top, top, for: .scrollContent)
        } else {
            content
        }
    }
}

extension View {
    func scrollTopMargin(_ top: CGFloat = 24) -> some View {
        modifier(ScrollTopMargin(top: top))
    }
}

extension AppTheme {
    /// Dynamic NSWindow surface for hand-built AppKit windows (new-download
    /// confirmation, countdown): white in light mode, the system window
    /// material in dark. Hand-built windows under the macOS 26+ SDK inherit
    /// the grey glass default, which clashed with the light theme.
    static let windowSurfaceNSColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .windowBackgroundColor
            : .white
    }
}

/// One source of truth for every scrollbar in the app. Configures the
/// system overlay scroller — thin, semi-transparent, auto-hiding, and
/// draggable — so the entire app shares one consistent look without custom
/// drawing. The overlay scroller floats over content without reserving a
/// gutter and appears only while scrolling or while the pointer hovers.
/// Apply-once per view instance: even no-op setter calls can invalidate
/// AppKit layout, and re-applying on every SwiftUI update (each frame of a
/// split-view divider drag) made the window jitter. The "configured" marker
/// is an associated object, so it lives and dies with the NSScrollView
/// instance; a view destroyed and recreated by SwiftUI is configured again.
@MainActor
enum AppScrollerStyle {
    private static var configuredMarkerKey: UInt8 = 0

    static func apply(to scrollView: NSScrollView) {
        let wasConfigured =
            objc_getAssociatedObject(scrollView, &configuredMarkerKey) != nil
        // Self-healing: AppKit can reset the style after us (system
        // preference is "always show scroll bars", screen changes), so a
        // previously marked view whose style drifted gets re-applied
        // instead of being skipped forever.
        if wasConfigured, scrollView.scrollerStyle == .overlay {
            return
        }
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        if !wasConfigured {
            objc_setAssociatedObject(
                scrollView, &configuredMarkerKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

/// SwiftUI owns the underlying NSScrollViews, so configure their AppKit
/// scrollers after the hierarchy has been attached to a window. Walking the
/// window's content view catches every NSScrollView — including
/// lazily-created ones in the detail panel, sheets, and popovers. The walk
/// runs on EVERY updateNSView (i.e. every SwiftUI re-render) with no
/// coalescing: `AppScrollerStyle.apply` is idempotent per scroll view (it
/// marks instances it has configured), so a walk over already-configured
/// views is a pure tree traversal. The previous 250 ms coalescing window
/// let freshly-recreated scrollers show the system-default legacy style
/// (thick, always visible, when the user's system preference is "always
/// show scroll bars") for up to a quarter second — the visible "thick bar
/// flashes then disappears" on detail-panel switches and settings sheets,
/// and a persistent thick bar on the task table after moving the window to
/// an external display. Window moves and screen-parameter changes also
/// trigger an immediate re-walk because AppKit can recreate scrollers when
/// a window changes screens. Attach this once per hosting window (main
/// window root, each sheet, each standalone window).
struct LightScrollerConfigurator: NSViewRepresentable {
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.window = nsView.window
        context.coordinator.walkIfNeeded(from: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopObserving()
    }

    @MainActor
    final class Coordinator {
        weak var window: NSWindow?
        private var observers: [NSObjectProtocol] = []

        init() {
            let center = NotificationCenter.default
            // AppKit may recreate scrollers when the window moves between
            // screens (backing changes). Re-walk immediately so the fresh
            // scrollers never linger in the legacy style.
            observers.append(
                center.addObserver(
                    forName: NSWindow.didMoveNotification, object: window, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.rewalk() }
                })
            observers.append(
                center.addObserver(
                    forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { self?.rewalk() }
                })
            // When the system scroll-bar preference flips mid-run ("Always"
            // ⇄ "When scrolling" ⇄ "Automatic", mouse plugged/unplugged),
            // AppKit can restyle existing scrollers to legacy. Re-apply our
            // overlay style immediately — the same re-force React Native
            // macOS performs on NSPreferredScrollerStyleDidChange.
            observers.append(
                center.addObserver(
                    forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.rewalk()
                    }
                })
        }

        func walkIfNeeded(from view: NSView, attempt: Int = 0) {
            guard let root = view.window?.contentView else {
                // The background NSView is typically NOT yet attached to
                // its window when SwiftUI first calls updateNSView, and for
                // static content (a settings sheet that stops re-rendering)
                // no further updateNSView may ever arrive. Retry on the next
                // run-loop turns until the hierarchy is ready — removing
                // this retry left freshly created scroll views permanently
                // unconfigured (thick legacy scrollers).
                if attempt < 10 {
                    DispatchQueue.main.async {
                        self.walkIfNeeded(from: view, attempt: attempt + 1)
                    }
                }
                return
            }
            Self.applyToScrollViews(in: root)
        }

        func rewalk() {
            guard let root = window?.contentView else { return }
            Self.applyToScrollViews(in: root)
        }

        func stopObserving() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
        }

        private static func applyToScrollViews(in root: NSView) {
            scrollViews(in: root).forEach(AppScrollerStyle.apply)
        }

        private static func scrollViews(in view: NSView) -> [NSScrollView] {
            var result = (view as? NSScrollView).map { [$0] } ?? []
            for subview in view.subviews {
                result.append(contentsOf: scrollViews(in: subview))
            }
            return result
        }
    }
}

/// Settings and detail actions share the same flat hover language. Applying
/// this style at the settings root also covers buttons added by future rows.
/// `prominent` renders the app's single filled treatment — the brand accent
/// — reserved for the primary action of a surface; everything else stays a
/// quiet hairline box so primary buttons read as the exception, not the norm.
struct FlatHoverButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        FlatHoverButtonLabel(configuration: configuration, prominent: prominent)
    }
}

private struct FlatHoverButtonLabel: View {
    let configuration: FlatHoverButtonStyle.Configuration
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        configuration.label
            // Hairline buttons echo the "Open file" affordance: hover lifts
            // the label (text and unstyled icons) to the brand accent on
            // top of the faint fill. Labels carrying their own explicit
            // style keep it.
            .foregroundStyle(labelColor)
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.cornerRadius)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cornerRadius)
                    .strokeBorder(outline, lineWidth: 1)
            )
            .opacity(isEnabled ? 1 : 0.45)
            .pointerCursorOnHover(isEnabled: isEnabled)
            .onHover { isHovering = $0 }
    }

    private var labelColor: Color {
        if prominent { return Color.white }
        return isHovering || configuration.isPressed ? AppTheme.accent : Color.primary
    }

    private var fill: Color {
        if prominent {
            return AppTheme.accent.opacity(
                configuration.isPressed ? 0.75 : isHovering ? 0.88 : 1
            )
        }
        return configuration.isPressed
            ? Color.primary.opacity(0.09)
            : isHovering ? Color.primary.opacity(0.05) : Color.clear
    }

    /// Prominent buttons carry their identity in the fill; a hairline
    /// outline would only fight it.
    private var outline: Color {
        prominent
            ? Color.clear
            : Color.primary.opacity(configuration.isPressed ? 0.20 : 0.12)
    }
}

/// Central design tokens for the MacIDM UI: a layered-card look (solid
/// surfaces separated by lightness, soft filled cards, per-category file
/// colors) with a youthful but desaturated palette; see product-spec §4.0. Every view pulls semantic colors from
/// here instead of raw `.blue`/`.green`/`.red`, so the app stays consistent
/// and the palette can evolve in one place.
enum AppTheme {
    /// Brand accent: #5B6CF0 light / #5F6BCB dark. SwiftUI `.tint` does NOT
    /// reach the task table's selected rows: those follow the bundle accent
    /// (`Resources/AccentColor.xcassets`, compiled by build-debug-app.sh into
    /// NSAccentColorName with the same two values; keep them in sync), and
    /// only when the system accent is set to Multicolor. Also drives the
    /// sidebar filter selection, the "Open file" hover color, filled primary buttons, the
    /// switch track, and the download progress bar tint — one color for
    /// every interactive/accent surface. The light indigo (HSL saturation
    /// 83%) glared on dark surfaces, so dark mode uses a calmer indigo
    /// (saturation ~51%) of the same hue that still keeps 4.7:1 against the
    /// white labels of filled buttons (light value: 4.3:1). Appearance
    /// dynamic, so `.opacity(_:)` derivatives such as `selectionFill`
    /// resolve per appearance too.
    static let accent = dynamicColor(light: 0x5B6CF0, dark: 0x5F6BCB)

    /// Shared navigation/list selection treatment. Keeping both surfaces on
    /// the same token makes a selected task read like the selected sidebar
    /// filter without covering status text or progress colors.
    static let selectionFill = accent.opacity(0.10)
    static let selectionOutline = accent.opacity(0.25)

    /// Positive terminal states (completed, verified).
    static let success = Color(red: 0.22, green: 0.67, blue: 0.47)
    /// Failures and destructive warnings.
    static let danger = Color(red: 0.88, green: 0.32, blue: 0.34)
    /// Paused / needs-attention states.
    static let warning = Color(red: 0.85, green: 0.58, blue: 0.20)

    // MARK: Text tokens
    //
    // The bright tokens above are tuned for icons, fills, and progress bars;
    // as text they fall below WCAG AA on white (success 2.9:1, warning
    // 2.6:1, danger 3.8:1, accent 4.3:1). Text uses these per-appearance
    // pairs instead: ≥4.5:1 on white and on the light zebra row (#F4F5F5);
    // softer, less saturated tints in dark mode that stay ≥4.5:1 on the
    // window surface (#323232), the table base (#1E1E1E), and the dark card
    // fill (#3C3C3C). Values track BrowserExtension tokens.css where those
    // already pass on every surface.

    /// Accent-colored text and links: #4C5BE0 light / #A0A6DC dark. The
    /// dark tint is desaturated to match the calmer dark accent and keeps
    /// 7.1:1 on #1E1E1E, 5.5:1 on #323232 and 4.7:1 on #3C3C3C.
    static let accentText = dynamicColor(light: 0x4C5BE0, dark: 0xA0A6DC)
    /// Positive status text: #1F7A52 light / #7CC9A2 dark.
    static let successText = dynamicColor(light: 0x1F7A52, dark: 0x7CC9A2)
    /// Failure / destructive text: #C9353B light / #F28B8F dark.
    static let dangerText = dynamicColor(light: 0xC9353B, dark: 0xF28B8F)
    /// Needs-attention text: #9A5B00 light / #E3AA55 dark.
    static let warningText = dynamicColor(light: 0x9A5B00, dark: 0xE3AA55)

    // MARK: Card surfaces
    //
    // Light mode keeps the flat look: no fill (the white window surface
    // shows through) and a 10% hairline. Dark mode expresses hierarchy by
    // lightness instead — a card is one step lighter than its surface
    // (#323232 → ≈#3C3C3C) and the outline softens, so the detail pane no
    // longer reads as a stack of wireframes.

    static let cardFill = dynamic { isDark in
        isDark ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 1, alpha: 0)
    }
    static let cardStroke = dynamic { isDark in
        isDark ? NSColor(white: 1, alpha: 0.07) : NSColor(white: 0, alpha: 0.10)
    }

    /// Status notices (error, missing file, media warning) keep their tinted
    /// box in light mode; in dark mode a saturated tint over the dark
    /// surface read as a red/brown slab, so the card turns neutral (the
    /// regular card fill/stroke) and only the icon and title carry the
    /// status color.
    static let dangerNoticeFill = notice(red: 0.88, green: 0.32, blue: 0.34, lightAlpha: 0.05, darkWhite: 0.05)
    static let dangerNoticeStroke = notice(red: 0.88, green: 0.32, blue: 0.34, lightAlpha: 0.25, darkWhite: 0.07)
    static let warningNoticeFill = notice(red: 0.85, green: 0.58, blue: 0.20, lightAlpha: 0.08, darkWhite: 0.05)
    static let warningNoticeStroke = notice(red: 0.85, green: 0.58, blue: 0.20, lightAlpha: 0.25, darkWhite: 0.07)

    /// Appearance-dynamic color, resolved by AppKit per view appearance
    /// (same mechanism as `windowSurfaceNSColor`), so no view needs to read
    /// `colorScheme` to pick a token.
    private static func dynamic(_ provider: @escaping @Sendable (_ isDark: Bool) -> NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                provider(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
            })
    }

    private static func dynamicColor(light: UInt32, dark: UInt32) -> Color {
        dynamic { isDark in
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }

    private static func notice(
        red: CGFloat, green: CGFloat, blue: CGFloat, lightAlpha: CGFloat, darkWhite: CGFloat
    ) -> Color {
        dynamic { isDark in
            isDark
                ? NSColor(white: 1, alpha: darkWhite)
                : NSColor(srgbRed: red, green: green, blue: blue, alpha: lightAlpha)
        }
    }

    // MARK: Surface layers (product-spec §4.0)
    //
    // Hierarchy is expressed by lightness, with solid colors only (no
    // materials): the list is the base, the sidebar and bars sit on a
    // slightly tinted layer, and cards/tiles are a soft raised fill instead
    // of an outlined wireframe. Dark mode keeps the existing pairing — list
    // on #1E1E1E, panes on the system window color.

    /// Task list / main content: white light, #1E1E1E dark.
    static let surfaceBase = dynamic { isDark in
        isDark ? .controlBackgroundColor : .white
    }
    /// Sidebars, status bar, bottom action bars: #F5F5F7 light, system
    /// window color dark.
    static let surfaceSidebar = dynamic { isDark in
        isDark ? .windowBackgroundColor : NSColor(srgbRed: 0.961, green: 0.961, blue: 0.969, alpha: 1)
    }
    /// Cards and stat tiles placed on a white (light) or window-colored
    /// (dark) pane: #F4F4F6 light, white 5% dark.
    static let surfaceRaised = dynamic { isDark in
        isDark ? NSColor(white: 1, alpha: 0.05) : NSColor(srgbRed: 0.957, green: 0.957, blue: 0.965, alpha: 1)
    }

    // MARK: Category colors (product-spec §4.0)

    /// One fixed color per download category, used for file-type badges and
    /// the sidebar category rows. Never used to express task state.
    static func categoryColor(for category: DownloadCategory) -> Color {
        switch category {
        case .video: categoryVideo
        case .audio: categoryAudio
        case .image: categoryImage
        case .document: categoryDocument
        case .archive: categoryArchive
        case .application: categoryApplication
        case .other: categoryOther
        }
    }

    private static let categoryVideo = dynamicColor(light: 0x5B6CF0, dark: 0x8E99F0)
    private static let categoryAudio = dynamicColor(light: 0xD9487D, dark: 0xEE8AAE)
    private static let categoryImage = dynamicColor(light: 0x1F9E8F, dark: 0x5CCFC0)
    private static let categoryDocument = dynamicColor(light: 0x2F86D6, dark: 0x74B5F0)
    private static let categoryArchive = dynamicColor(light: 0xC27A12, dark: 0xE6B15A)
    private static let categoryApplication = dynamicColor(light: 0x8757E0, dark: 0xB394F2)
    private static let categoryOther = dynamicColor(light: 0x7A7F8C, dark: 0xA3A8B5)

    /// Settings sidebar icon for the 智能命名 page. The seven category colors
    /// already cover the other pages, so this coral stays distinct from them
    /// and from the status colors.
    static let settingsSmartNamingIcon = dynamicColor(light: 0xEF7A5C, dark: 0xF4A48C)

    // MARK: Typography (product-spec §4.0)

    /// Four steps only; numbers use `.monospacedDigit()` at the call site.
    enum Typography {
        /// Window / pane title: 15 semibold.
        static let title = Font.system(size: 15, weight: .semibold)
        /// Section title: 13 semibold.
        static let sectionTitle = Font.system(size: 13, weight: .semibold)
        /// Body: 13 regular.
        static let body = Font.system(size: 13)
        /// Secondary / caption: 11 regular.
        static let caption = Font.system(size: 11)
        /// Small uppercase-style group header in sidebars: 11 medium.
        static let groupHeader = Font.system(size: 11, weight: .medium)
        /// Large stat-tile value: 17 semibold rounded.
        static let statValue = Font.system(size: 17, weight: .semibold, design: .rounded)
    }

    // MARK: Motion (product-spec §4.0)

    enum Motion {
        /// Hover, selection, and disclosure transitions. Never applied to
        /// progress bars or task-table rows.
        static let quick = Animation.easeOut(duration: 0.15)
    }

    /// Spacing scale: 4 / 8 / 12 / 16 / 24.
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    /// Controls 6, cards 10, popover-style panels 12.
    static let cornerRadius: CGFloat = 6
    static let cardRadius: CGFloat = 10
    static let panelRadius: CGFloat = 12

    /// Hairline separators are the primary section boundary instead of
    /// filled card backgrounds.
    static var hairline: some ShapeStyle {
        Color.primary.opacity(0.08)
    }

    /// Major window boundaries need more contrast than card-internal
    /// hairlines. `primary` keeps the separator white in dark mode and dark
    /// in light mode while remaining quieter than text.
    static var structuralHairline: some ShapeStyle {
        Color.primary.opacity(0.18)
    }

    /// Status color mapping shared by the table cells and the detail panel.
    /// Bright values: use for status icons, fills, and bars. Status TEXT
    /// goes through `statusTextColor(for:)`.
    static func statusColor(for status: AppTaskStatus) -> Color {
        switch status {
        case .completed: success
        case .failed, .storageError, .filenameConflict, .needsRestart, .takeoverConflict: danger
        case .takeoverPending: accent
        case .paused: warning
        case .cancelled: .secondary
        case .probing: .secondary
        default: accent
        }
    }

    /// Status text mapping. Completed text is deliberately low-emphasis
    /// (product-spec §4: the table shows completion as quiet text) — the
    /// green check icon already carries the state, and a column of green
    /// words turned every finished list into a wall of green.
    static func statusTextColor(for status: AppTaskStatus) -> Color {
        switch status {
        case .completed: .secondary
        case .failed, .storageError, .filenameConflict, .needsRestart, .takeoverConflict: dangerText
        case .takeoverPending: accentText
        case .paused: warningText
        case .cancelled: .secondary
        case .probing: .secondary
        default: accentText
        }
    }

    /// Harmonious mid-saturation palette for per-segment progress blocks.
    static let segmentPalette: [Color] = [
        Color(red: 0.357, green: 0.424, blue: 0.941),  // indigo
        Color(red: 0.20, green: 0.72, blue: 0.66),  // teal
        Color(red: 0.60, green: 0.42, blue: 0.94),  // violet
        Color(red: 0.94, green: 0.47, blue: 0.36),  // coral
        Color(red: 0.29, green: 0.64, blue: 0.91),  // sky
        Color(red: 0.88, green: 0.40, blue: 0.60),  // rose
        Color(red: 0.44, green: 0.70, blue: 0.34),  // leaf
        Color(red: 0.91, green: 0.64, blue: 0.24),  // amber
    ]
}

/// Applies `AppTheme.Motion.quick` to changes of `value`, or no animation
/// when the system's Reduce Motion setting is on.
struct QuickAnimation<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : AppTheme.Motion.quick, value: value)
    }
}

extension View {
    /// Quick hover/selection/disclosure transition that honors Reduce Motion.
    func quickAnimation<Value: Equatable>(value: Value) -> some View {
        modifier(QuickAnimation(value: value))
    }
}

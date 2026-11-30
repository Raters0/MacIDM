import AppKit
import SwiftUI

/// App-wide theme switch. The whole app follows one `NSApp.appearance`:
/// every window, panel, sheet and the menu-bar panel inherit it, both their
/// AppKit chrome and their SwiftUI content.
///
/// SwiftUI's `preferredColorScheme` was used before and is deliberately not
/// used any more: switching it from an explicit scheme back to `nil`
/// ("跟随系统") left hosted content stuck on the old scheme while the window
/// chrome had already followed the system, producing a light title bar over
/// dark content, and some windows ignored a change entirely.
@MainActor
enum AppAppearance {
    static func apply(_ scheme: AppColorScheme) {
        NSApp?.appearance = scheme.nsAppearance
    }
}

/// Clears any per-window appearance so the window inherits the app's.
struct WindowAppearanceConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        clear(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        clear(nsView)
    }

    private func clear(_ view: NSView) {
        DispatchQueue.main.async {
            if view.window?.appearance != nil {
                view.window?.appearance = nil
            }
        }
    }
}

extension AppColorScheme {
    /// AppKit appearance for the setting; `nil` follows the system.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Hosted windows inherit the app-wide appearance (`AppAppearance`); this
/// only clears stale per-window overrides and makes sure the theme is
/// applied before the first window shows.
struct AppThemedWindow: ViewModifier {
    @ObservedObject var settings: AppSettings

    func body(content: Content) -> some View {
        content
            .background(WindowAppearanceConfigurator())
            .onAppear { AppAppearance.apply(settings.colorScheme) }
    }
}

extension View {
    func appThemedWindow(_ settings: AppSettings) -> some View {
        modifier(AppThemedWindow(settings: settings))
    }
}

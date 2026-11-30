import AppKit
import SwiftUI

@MainActor
final class SchedulerWindowPresenter: NSObject, NSWindowDelegate {
    static let shared = SchedulerWindowPresenter()
    private var window: NSWindow?

    func show(model: AppModel) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1_040, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "调度器")
        window.identifier = NSUserInterfaceItemIdentifier("macidm-scheduler")
        window.contentMinSize = NSSize(width: 880, height: 420)
        let toolbar = NSToolbar(identifier: "MacIDMSchedulerTitlebar")
        toolbar.displayMode = .iconOnly
        toolbar.showsBaselineSeparator = true
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        let hostingController = NSHostingController(rootView: SchedulerWindowRoot(model: model))
        // The window owns its size. By default the hosting controller also
        // pushed the SwiftUI content's size onto the window, which pinned
        // the height so the window could not be resized vertically.
        hostingController.sizingOptions = []
        window.contentViewController = hostingController
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("MacIDMScheduler")
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

private struct SchedulerWindowRoot: View {
    @ObservedObject var model: AppModel

    var body: some View {
        SchedulerView(model: model)
            .environmentObject(model)
            .tint(AppTheme.accent)
            .appThemedWindow(model.settings)
    }
}

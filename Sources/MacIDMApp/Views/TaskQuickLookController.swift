import AppKit
@preconcurrency import Quartz

/// Quick Look for selected completed tasks (product-spec §4.1 "快速查看").
///
/// QLPreviewPanel finds its controller by walking the responder chain of the
/// main window, so this responder inserts itself right after the window
/// (`window → controller → previous nextResponder`). It does not observe the
/// model: the table forwards selection changes, and those are ignored unless
/// the panel is visible and controlled by this object, so nothing runs on the
/// progress path.
@MainActor
final class TaskQuickLookController: NSResponder {
    static let shared = TaskQuickLookController()

    private weak var model: AppModel?
    private weak var hostWindow: NSWindow?
    private var items: [URL] = []
    private var spaceKeyMonitor: Any?

    override init() {
        super.init()
    }

    required init?(coder: NSCoder) {
        nil
    }

    /// Optional regardless of how the SDK annotates `shared()`.
    private static var sharedPanel: QLPreviewPanel? {
        QLPreviewPanel.shared()
    }

    private var isControllingVisiblePanel: Bool {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = Self.sharedPanel else {
            return false
        }
        return panel.isVisible && (panel.dataSource as AnyObject?) === self
    }

    /// Selected, previewable files in the order the list shows them.
    private static func previewableURLs(in model: AppModel) -> [URL] {
        let selection = model.selectedTaskIDs
        guard !selection.isEmpty else { return [] }
        return model.filteredTasks
            .filter { selection.contains($0.id) }
            .compactMap { TaskFileAccessPolicy.availableFileURL(for: $0) }
    }

    static func canPreviewSelection(of model: AppModel) -> Bool {
        !previewableURLs(in: model).isEmpty
    }

    /// The 「任务 > 暂停 / 继续」 Space shortcut: closes a visible preview,
    /// otherwise previews an inert completed selection, otherwise keeps the
    /// original pause/resume behaviour.
    func handleSpace(model: AppModel) {
        if isControllingVisiblePanel {
            Self.sharedPanel?.orderOut(nil)
            return
        }
        switch TaskFileAccessPolicy.spaceAction(for: model.selectedTasks) {
        case .quickLook:
            show(model: model)
        case .togglePauseResume:
            model.togglePauseResumeSelection()
        case .none:
            break
        }
    }

    /// Space while the task table has keyboard focus. An unmodified Space
    /// menu key equivalent never reached the 「暂停 / 继续」 item from the
    /// focused table, so the table's own key events are intercepted here.
    /// Only a plain, non-repeating Space in a non-panel window whose first
    /// responder is a table view is consumed; text fields (search, rename)
    /// and the Quick Look panel itself keep their own Space handling.
    func installSpaceKeyMonitor(model: AppModel) {
        self.model = model
        guard spaceKeyMonitor == nil else { return }
        spaceKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            nonisolated(unsafe) let event = event
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, let model = self.model, Self.isTableSpace(event) else { return false }
                self.handleSpace(model: model)
                return true
            }
            return handled ? nil : event
        }
    }

    private static func isTableSpace(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard event.keyCode == 49, modifiers.isEmpty, !event.isARepeat,
            let window = event.window, !(window is NSPanel)
        else { return false }
        return window.firstResponder is NSTableView
    }

    func toggle(model: AppModel) {
        if isControllingVisiblePanel {
            Self.sharedPanel?.orderOut(nil)
        } else {
            show(model: model)
        }
    }

    func show(model: AppModel) {
        let urls = Self.previewableURLs(in: model)
        guard !urls.isEmpty, let window = NSApp.mainWindow ?? NSApp.keyWindow,
            let panel = Self.sharedPanel
        else {
            AppLogger.shared.info(.ui, "quick look skipped: previewable=\(Self.previewableURLs(in: model).count)")
            return
        }
        self.model = model
        items = urls
        attach(to: window)
        if isControllingVisiblePanel {
            panel.reloadData()
            return
        }
        panel.makeKeyAndOrderFront(nil)
        // The panel looks for its controller along the responder chain when
        // it opens. If SwiftUI rewired the window's `nextResponder` and the
        // lookup missed this object, feed the panel directly instead of
        // leaving it empty.
        if (panel.dataSource as AnyObject?) !== self {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
        }
        AppLogger.shared.info(.ui, "quick look opened items=\(urls.count)")
    }

    /// Called by the table on every committed selection change (arrow keys
    /// included). Cheap no-op unless this controller drives a visible panel.
    func selectionDidChange() {
        guard isControllingVisiblePanel, let model else { return }
        items = Self.previewableURLs(in: model)
        Self.sharedPanel?.reloadData()
    }

    private func attach(to window: NSWindow) {
        if hostWindow !== window, let previous = hostWindow, previous.nextResponder === self {
            previous.nextResponder = nextResponder
        }
        hostWindow = window
        var responder: NSResponder? = window.nextResponder
        while let current = responder {
            if current === self { return }
            responder = current.nextResponder
        }
        nextResponder = window.nextResponder
        window.nextResponder = self
    }

    // MARK: QLPreviewPanelController (informal protocol on NSObject)

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        nonisolated(unsafe) let panel = panel
        MainActor.assumeIsolated {
            panel?.dataSource = self
            panel?.delegate = self
            panel?.reloadData()
        }
    }

    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        nonisolated(unsafe) let panel = panel
        MainActor.assumeIsolated {
            panel?.dataSource = nil
            panel?.delegate = nil
            items = []
        }
    }
}

extension TaskQuickLookController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { items.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let url: URL? = MainActor.assumeIsolated {
            items.indices.contains(index) ? items[index] : nil
        }
        return url.map { $0 as NSURL }
    }

    /// Arrow keys pressed while the panel is key move the table selection,
    /// which in turn reloads the preview through `selectionDidChange`.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        nonisolated(unsafe) let event = event
        return MainActor.assumeIsolated {
            guard let event, event.type == .keyDown,
                [123, 124, 125, 126].contains(event.keyCode),
                let responder = hostWindow?.firstResponder
            else { return false }
            responder.keyDown(with: event)
            return true
        }
    }
}

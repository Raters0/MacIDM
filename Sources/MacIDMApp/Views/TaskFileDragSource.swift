import AppKit
import SwiftUI

/// File drag-out for the task table (product-spec §4.1 "拖出文件").
///
/// A transparent AppKit view laid over every table cell starts an ordinary
/// `NSDraggingSession` whose items are the file URLs themselves, the form
/// Finder copies as files. SwiftUI's `TableRow.itemProvider` was tried first
/// and never delivered a file: Finder showed the copy badge and wrote
/// nothing, whichever item-provider registration was used.
///
/// The view only takes over a plain press on a row that has a file to offer,
/// and decides by direction once the pointer has moved: mostly horizontal
/// drags the file out, mostly vertical is replayed to the table as
/// rubber-band selection. Everything else (modifier clicks, double clicks,
/// rows without a file, and a press released without moving) is handed to
/// the table unchanged, so selection and the context menu behave as before.
/// Nothing here runs on the progress path.
struct TaskFileDragSource: NSViewRepresentable {
    let model: AppModel
    let taskID: UUID

    func makeNSView(context: Context) -> DragSourceView {
        let view = DragSourceView(frame: .zero)
        view.model = model
        view.taskID = taskID
        return view
    }

    func updateNSView(_ nsView: DragSourceView, context: Context) {
        nsView.model = model
        nsView.taskID = taskID
    }

    /// Files to drag for a press on `taskID`: every selected row's file when
    /// the pressed row is part of the selection, otherwise just its own.
    @MainActor
    static func dragURLs(for taskID: UUID, model: AppModel) -> [URL] {
        let ids: Set<UUID> = model.selectedTaskIDs.contains(taskID) ? model.selectedTaskIDs : [taskID]
        return model.tasks
            .filter { ids.contains($0.id) }
            .compactMap { TaskFileAccessPolicy.availableFileURL(for: $0) }
    }

    final class DragSourceView: NSView, NSDraggingSource {
        weak var model: AppModel?
        var taskID: UUID?

        private static let dragThreshold: CGFloat = 4

        override func mouseDown(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
            guard modifiers.isEmpty, event.clickCount == 1, let model, let taskID, let window else {
                super.mouseDown(with: event)
                return
            }
            let urls = TaskFileDragSource.dragURLs(for: taskID, model: model)
            guard !urls.isEmpty else {
                super.mouseDown(with: event)
                return
            }
            let start = event.locationInWindow
            while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
                if next.type == .leftMouseUp {
                    // A click, not a drag: let the table handle the press as
                    // usual, with the release queued for its own tracking.
                    window.postEvent(next, atStart: true)
                    super.mouseDown(with: event)
                    return
                }
                let deltaX = abs(next.locationInWindow.x - start.x)
                let deltaY = abs(next.locationInWindow.y - start.y)
                guard hypot(deltaX, deltaY) >= Self.dragThreshold else { continue }
                if deltaX > deltaY {
                    // Mostly horizontal: drag the file(s) out.
                    beginFileDrag(urls: urls, event: event)
                } else {
                    // Mostly vertical: rubber-band selection. Replay the
                    // press to the table with this movement queued so its
                    // own tracking continues from the original point.
                    window.postEvent(next, atStart: true)
                    super.mouseDown(with: event)
                }
                return
            }
        }

        private func beginFileDrag(urls: [URL], event: NSEvent) {
            let origin = convert(event.locationInWindow, from: nil)
            let items = urls.enumerated().map { index, url -> NSDraggingItem in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
                let icon = NSWorkspace.shared.icon(forFile: url.path)
                let offset = CGFloat(min(index, 4)) * 3
                item.setDraggingFrame(
                    NSRect(x: origin.x - 16 + offset, y: origin.y - 16 - offset, width: 32, height: 32),
                    contents: icon
                )
                return item
            }
            AppLogger.shared.info(.ui, "drag out started files=\(urls.count)")
            beginDraggingSession(with: items, event: event, source: self)
        }

        /// Copy only, and only to other apps: the file is never moved, and
        /// the main window's own link drop target must not receive it.
        func draggingSession(
            _ session: NSDraggingSession,
            sourceOperationMaskFor context: NSDraggingContext
        ) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }

        func draggingSession(
            _ session: NSDraggingSession,
            endedAt screenPoint: NSPoint,
            operation: NSDragOperation
        ) {
            let outcome = operation.isEmpty ? "not accepted" : "copied"
            AppLogger.shared.info(.ui, "drag out ended: \(outcome)")
        }
    }
}

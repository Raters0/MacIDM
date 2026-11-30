import AppKit
import Foundation

/// Minimal state needed to put one removed record back (technical-spec §7.2
/// "撤销删除"): the record, its list position, and its source-URL vault entry
/// so a restored paused task survives a restart without a browser refetch.
struct TaskRemovalSnapshot: Sendable, Equatable {
    let task: AppTask
    let index: Int
    let sourceURLEntry: SourceURLVault.Entry?
    /// Files 「移到废纸篓」 moved to the Trash, put back on undo.
    var trashedFiles: [TrashedFile] = []
}

/// One file moved to the Trash by a removal: where it was, and where the
/// system put it.
struct TrashedFile: Sendable, Equatable {
    let originalURL: URL
    let trashedURL: URL
}

/// Pure rules behind undoable record removal.
enum TaskRemovalUndo {
    /// Shared with text editing in the same window, so the cap stays modest.
    static let maximumDepth = 20

    /// 「仅删除记录」 and 「移到废纸篓」 are undoable (「彻底删除」 never is),
    /// and only for records whose removal is fully reversible in-process:
    /// CLI mirror rows delete their authoritative CLI JSON, and a browser
    /// takeover that is still live (non-terminal task) releases its
    /// reservation and tells Chrome the submission was abandoned. A
    /// takeover record left on a finished task is only bookkeeping and
    /// must not block undo: every browser-originated download keeps one,
    /// which made ⌘Z a no-op for all of them. When files go to the Trash, an active task is excluded
    /// too: its removal finishes asynchronously after the transfer drains,
    /// so its partial files cannot be tracked for putting back.
    static func isUndoable(
        _ task: AppTask,
        hasBrowserTakeover: Bool,
        fileRemoval: AppModel.TaskFileRemoval = .keepFiles
    ) -> Bool {
        switch fileRemoval {
        case .keepFiles:
            break
        case .moveToTrash:
            if task.status.isActive { return false }
        case .deletePermanently:
            return false
        }
        if hasBrowserTakeover && !task.status.isTerminal { return false }
        return !task.isCLIManaged
            && task.status != .takeoverPending && task.status != .takeoverConflict
    }

    static func actionName(for fileRemoval: AppModel.TaskFileRemoval) -> String {
        switch fileRemoval {
        case .moveToTrash: String(localized: "移到废纸篓")
        case .keepFiles, .deletePermanently: String(localized: "删除记录")
        }
    }

    /// Captures snapshots in the CURRENT list order, before anything is
    /// removed, so ascending re-insertion reproduces the original positions.
    static func snapshots(
        of ids: Set<UUID>,
        in tasks: [AppTask],
        isUndoable: (AppTask) -> Bool,
        vaultEntries: [UUID: SourceURLVault.Entry]
    ) -> [TaskRemovalSnapshot] {
        tasks.enumerated().compactMap { index, task in
            guard ids.contains(task.id), isUndoable(task) else { return nil }
            return TaskRemovalSnapshot(task: task, index: index, sourceURLEntry: vaultEntries[task.id])
        }
    }

    /// The record as it comes back: nothing ever auto-resumes a network
    /// transfer, so active and queued states land on `paused`; a cancel in
    /// flight stays cancelled; a queue deleted meanwhile falls back to the
    /// main queue.
    static func restoredTask(_ task: AppTask, existingQueueIDs: Set<UUID>, now: Date) -> AppTask {
        var restored = task
        switch task.status {
        case .queued, .probing, .running, .pausing, .verifying:
            restored.status = .paused
        case .cancelling:
            restored.status = .cancelled
        default:
            break
        }
        restored.bytesPerSecond = 0
        if let queueID = restored.queueID, !existingQueueIDs.contains(queueID) {
            restored.queueID = nil
        }
        restored.updatedAt = now
        return restored
    }

    /// Re-inserts snapshots in ascending original index, skipping records
    /// that are still (or again) present.
    static func reinsert(
        _ snapshots: [TaskRemovalSnapshot],
        into tasks: inout [AppTask],
        transform: (AppTask) -> AppTask
    ) -> [UUID] {
        var restoredIDs: [UUID] = []
        for snapshot in snapshots.sorted(by: { $0.index < $1.index }) {
            guard !tasks.contains(where: { $0.id == snapshot.task.id }) else { continue }
            let position = min(max(0, snapshot.index), tasks.count)
            tasks.insert(transform(snapshot.task), at: position)
            restoredIDs.append(snapshot.task.id)
        }
        return restoredIDs
    }

    static func applyDepthLimit(to undoManager: UndoManager) {
        if undoManager.levelsOfUndo == 0 || undoManager.levelsOfUndo > maximumDepth {
            undoManager.levelsOfUndo = maximumDepth
        }
    }
}

/// Lets the undo handler reach its manager without capturing a non-Sendable
/// reference; undo handlers always run on the main thread.
private struct UndoManagerReference: @unchecked Sendable {
    weak var manager: UndoManager?
}

extension AppModel {
    /// 「仅删除记录」 or 「移到废纸篓」 for a set of tasks, registering one undo
    /// step for the undoable part of the batch. 「彻底删除」 does not come
    /// through here.
    func removeRecords(
        _ ids: Set<UUID>,
        fileRemoval: TaskFileRemoval = .keepFiles,
        undoManager environmentUndoManager: UndoManager?
    ) {
        let targets = ids.filter { id in task(with: id)?.isRemovableFromApp ?? false }
        guard !targets.isEmpty else { return }
        // Edit > Undo (⌘Z) sends `undo:` up the responder chain to the main
        // window, which undoes on `NSWindow.undoManager`. SwiftUI's
        // environment value is nil inside context menus and may not be that
        // same manager elsewhere, so register on the window's manager and
        // keep the environment value only as a fallback.
        let undoManager = NSApp?.mainWindow?.undoManager ?? environmentUndoManager
        var snapshots: [TaskRemovalSnapshot] = []
        if undoManager != nil, fileRemoval != .deletePermanently {
            let takeoverTaskIDs = Set(browserTakeovers.map(\.taskID))
            snapshots = TaskRemovalUndo.snapshots(
                of: targets,
                in: tasks,
                isUndoable: {
                    TaskRemovalUndo.isUndoable(
                        $0, hasBrowserTakeover: takeoverTaskIDs.contains($0.id), fileRemoval: fileRemoval)
                },
                vaultEntries: sourceURLVault.load()
            )
        }
        var trashedByTask: [UUID: [TrashedFile]] = [:]
        for id in targets {
            trashedByTask[id] = remove(id, fileRemoval: fileRemoval)
        }
        for index in snapshots.indices {
            snapshots[index].trashedFiles = trashedByTask[snapshots[index].task.id] ?? []
        }
        let undoTarget = undoManager == nil ? "none" : "registered"
        AppLogger.shared.info(
            .ui,
            "removed records count=\(targets.count) undoable=\(snapshots.count) undo=\(undoTarget)"
        )
        guard let undoManager, !snapshots.isEmpty else { return }
        TaskRemovalUndo.applyDepthLimit(to: undoManager)
        let reference = UndoManagerReference(manager: undoManager)
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.restoreRemovedTasks(snapshots, fileRemoval: fileRemoval, undoManager: reference.manager)
            }
        }
        undoManager.setActionName(TaskRemovalUndo.actionName(for: fileRemoval))
    }

    /// Undo side of `removeRecords`. Puts trashed files back first, then the
    /// records, and registers the matching redo, which runs the ordinary
    /// removal path again.
    func restoreRemovedTasks(
        _ snapshots: [TaskRemovalSnapshot],
        fileRemoval: TaskFileRemoval = .keepFiles,
        undoManager: UndoManager?
    ) {
        // A running task's removal finishes asynchronously after its
        // execution drains; an undo that arrives first must not duplicate it.
        let pending = pendingRemovals
        let restorable = snapshots.filter { !pending.contains($0.task.id) }
        var missingFileTaskIDs: Set<UUID> = []
        for snapshot in restorable {
            let failed = Self.putBackTrashedFiles(snapshot.trashedFiles)
            let destination = URL(fileURLWithPath: snapshot.task.destinationPath).standardizedFileURL
            if snapshot.task.status == .completed, failed.contains(destination) {
                missingFileTaskIDs.insert(snapshot.task.id)
            }
        }
        let queueIDs = Set(queues.map(\.id))
        let now = Date()
        var updated = tasks
        let restoredIDs = TaskRemovalUndo.reinsert(restorable, into: &updated) { task in
            var restored = TaskRemovalUndo.restoredTask(task, existingQueueIDs: queueIDs, now: now)
            if missingFileTaskIDs.contains(task.id) {
                restored.fileMissing = true
            }
            return restored
        }
        guard !restoredIDs.isEmpty else { return }
        tasks = updated
        for snapshot in restorable where restoredIDs.contains(snapshot.task.id) {
            guard let entry = snapshot.sourceURLEntry, let url = URL(string: entry.url) else { continue }
            let remaining = entry.expiresAt.timeIntervalSince(now)
            if remaining > 0 {
                sourceURLVault.store(id: snapshot.task.id, url: url, now: now, ttl: remaining)
            }
        }
        tableSynchronizer.replaceAllLive(tasks)
        exportStatus()
        tryPersistOrPresentError(immediate: true)
        AppLogger.shared.info(
            .download,
            "restored removed tasks count=\(restoredIDs.count) filesNotRestored=\(missingFileTaskIDs.count)"
        )
        selectTasks(Set(restoredIDs))
        guard let undoManager else { return }
        let ids = Set(restoredIDs)
        let reference = UndoManagerReference(manager: undoManager)
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.removeRecords(ids, fileRemoval: fileRemoval, undoManager: reference.manager)
            }
        }
        undoManager.setActionName(TaskRemovalUndo.actionName(for: fileRemoval))
    }

    /// Moves trashed files back to where they were. A file is left in the
    /// Trash when something now occupies its original path or the move
    /// fails; nothing is ever overwritten. Returns the original URLs that
    /// were not restored.
    static func putBackTrashedFiles(
        _ files: [TrashedFile],
        fileManager: FileManager = .default
    ) -> Set<URL> {
        var failed: Set<URL> = []
        for file in files {
            let original = file.originalURL.standardizedFileURL
            guard !fileManager.fileExists(atPath: original.path),
                fileManager.fileExists(atPath: file.trashedURL.path)
            else {
                if !fileManager.fileExists(atPath: original.path) { failed.insert(original) }
                continue
            }
            do {
                try fileManager.createDirectory(
                    at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.moveItem(at: file.trashedURL, to: original)
            } catch {
                failed.insert(original)
            }
        }
        return failed
    }
}

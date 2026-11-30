import AppKit
import SwiftUI

/// Read-only log body backed by one `NSTextView`, so a mouse drag can select
/// across any number of lines and ⌘C / ⌘A behave like any text view. A
/// per-line SwiftUI `Text` with `.textSelection` cannot extend a selection
/// past its own line, which cut multi-line drags off half-way.
///
/// Streaming updates never fight the reader: while text is selected or the
/// view is scrolled away from the bottom, new lines are held back and applied
/// once the reader returns (or immediately when `revision` changes, i.e. a
/// filter, search, clear, or manual refresh).
struct LogTextView: NSViewRepresentable {
    let lines: [String]
    /// Changes when the content must be replaced right away regardless of
    /// the reader's position.
    let revision: String
    let followsTail: Bool

    final class Coordinator {
        var appliedLines: [String] = []
        var appliedRevision: String?
        var followedTail = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.drawsBackground = false
            textView.textContainerInset = NSSize(width: 6, height: 4)
            textView.isAutomaticLinkDetectionEnabled = false
            textView.usesFindBar = true
            textView.isIncrementalSearchingEnabled = true
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView,
            let storage = textView.textStorage
        else { return }
        let coordinator = context.coordinator
        let followTurnedOn = followsTail && !coordinator.followedTail
        coordinator.followedTail = followsTail

        let mustReplace = coordinator.appliedRevision != revision
        if !mustReplace {
            if coordinator.appliedLines == lines {
                if followTurnedOn { textView.scrollToEndOfDocument(nil) }
                return
            }
            let isReading = textView.selectedRange().length > 0 || !Self.isScrolledToBottom(scrollView)
            if isReading && !followTurnedOn { return }
        }

        storage.setAttributedString(Self.attributedText(for: lines))
        coordinator.appliedLines = lines
        coordinator.appliedRevision = revision
        if followsTail {
            textView.scrollToEndOfDocument(nil)
        }
    }

    private static func isScrolledToBottom(_ scrollView: NSScrollView) -> Bool {
        guard let documentView = scrollView.documentView else { return true }
        let visible = scrollView.contentView.bounds
        return visible.maxY >= documentView.bounds.height - 4
    }

    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    /// Colors each line by part: a quiet timestamp, the `[level]` token in
    /// its level color, the `[category]` token in the accent text color and
    /// the message in the label color. Lines that do not match the logger's
    /// `timestamp [level] [category] message` prefix keep one label color.
    /// Runs only when the content is replaced (at most 500 lines every 2 s).
    private static func attributedText(for lines: [String]) -> NSAttributedString {
        // Built per call, not as statics: AppKit paragraph styles are not
        // Sendable, and this runs only when the content is replaced.
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        let palette = LogLinePalette()
        let result = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            if let parts = LogLineParts(line: line) {
                append(String(parts.timestamp), color: palette.timestamp, to: result, paragraph: paragraph)
                append(
                    String(parts.level),
                    color: palette.color(forLevel: parts.levelName),
                    to: result,
                    paragraph: paragraph
                )
                append(String(parts.category), color: palette.category, to: result, paragraph: paragraph)
                append(String(parts.message), color: palette.message, to: result, paragraph: paragraph)
            } else {
                append(line, color: palette.message, to: result, paragraph: paragraph)
            }
            if index < lines.count - 1 {
                append("\n", color: palette.message, to: result, paragraph: paragraph)
            }
        }
        return result
    }

    private static func append(
        _ text: String,
        color: NSColor,
        to result: NSMutableAttributedString,
        paragraph: NSParagraphStyle
    ) {
        guard !text.isEmpty else { return }
        result.append(
            NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            ))
    }
}

/// Per-part log colors, resolved once per content replacement.
private struct LogLinePalette {
    let timestamp = NSColor.secondaryLabelColor
    let category = NSColor(AppTheme.accentText)
    let message = NSColor.labelColor
    let error = NSColor(AppTheme.dangerText)
    let warning = NSColor(AppTheme.warningText)

    func color(forLevel level: Substring) -> NSColor {
        switch level {
        case "error": error
        case "warning": warning
        case "debug": .tertiaryLabelColor
        default: .secondaryLabelColor
        }
    }
}

/// Cheap prefix scan of one `AppLogger` line,
/// `timestamp [level] [category] message`, into four slices whose
/// concatenation is exactly the original line (copy and find see the same
/// text). `timestamp` keeps its trailing space, `level` and `category` keep
/// their brackets (and `level` the space before `[category]`), and `message`
/// is the rest with its leading space. Returns nil — whole-line label color
/// — unless the level is one the logger writes and the tokens are joined by
/// exactly `"] ["`.
struct LogLineParts: Equatable {
    let timestamp: Substring
    let level: Substring
    let levelName: Substring
    let category: Substring
    let message: Substring

    private static let levels: Set<Substring> = ["debug", "info", "warning", "error"]

    init?(line: String) {
        guard let levelOpen = line.firstIndex(of: "["), levelOpen > line.startIndex else { return nil }
        guard line[line.index(before: levelOpen)] == " " else { return nil }
        let nameStart = line.index(after: levelOpen)
        guard let levelClose = line[nameStart...].firstIndex(of: "]") else { return nil }
        let name = line[nameStart..<levelClose]
        guard Self.levels.contains(name) else { return nil }
        let afterLevel = line.index(after: levelClose)
        guard line[afterLevel...].hasPrefix(" [") else { return nil }
        let categoryOpen = line.index(after: afterLevel)
        let categoryNameStart = line.index(after: categoryOpen)
        guard let categoryClose = line[categoryNameStart...].firstIndex(of: "]"),
            categoryClose > categoryNameStart
        else { return nil }
        let messageStart = line.index(after: categoryClose)
        timestamp = line[line.startIndex..<levelOpen]
        level = line[levelOpen..<categoryOpen]
        levelName = name
        category = line[categoryOpen..<messageStart]
        message = line[messageStart...]
    }
}

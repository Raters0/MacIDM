import Foundation

/// Presentation-only transformations for the New Download window. Pure and
/// nonisolated so the window's display rules are unit-testable without a view.
enum NewDownloadPresentation {
    /// One-line display form of a single address.
    struct CompactAddress: Equatable, Sendable {
        /// Host plus path; the view middle-truncates it to one line.
        let text: String
        /// True when a query string or fragment was left out of `text`, so the
        /// view can mark the line as abbreviated.
        let omitsQueryOrFragment: Bool
    }

    /// Collapsed display string for an address: `host/path`, never the query
    /// string, fragment, scheme or userinfo. Only the display is shortened —
    /// callers keep and submit the original value untouched.
    ///
    /// Parsing is deliberately textual rather than `URLComponents`-based so the
    /// result is identical across Foundation versions (IDN hosts, unencoded
    /// characters) and nothing is decoded or re-encoded. Text that does not
    /// look like a single `scheme://authority` address is returned trimmed.
    static func compactAddress(_ raw: String) -> CompactAddress {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let unchanged = CompactAddress(text: trimmed, omitsQueryOrFragment: false)
        guard !trimmed.isEmpty,
            !trimmed.contains(where: { $0.isWhitespace || $0.isNewline }),
            let separator = trimmed.range(of: "://")
        else { return unchanged }
        let scheme = trimmed[..<separator.lowerBound]
        guard !scheme.isEmpty,
            scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) })
        else { return unchanged }

        var remainder = trimmed[separator.upperBound...]
        var omitsQueryOrFragment = false
        if let cut = remainder.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            omitsQueryOrFragment = true
            remainder = remainder[..<cut]
        }

        let authorityEnd = remainder.firstIndex(of: "/") ?? remainder.endIndex
        var authority = remainder[..<authorityEnd]
        // Userinfo (user:password@) is never displayed.
        if let at = authority.lastIndex(of: "@") {
            authority = authority[authority.index(after: at)...]
        }
        guard !authority.isEmpty else { return unchanged }

        var path = String(remainder[authorityEnd...])
        if path == "/" { path = "" }
        return CompactAddress(text: String(authority) + path, omitsQueryOrFragment: omitsQueryOrFragment)
    }

    /// Compact summary of advanced options that differ from their defaults,
    /// shown next to the collapsed "高级选项" title so a non-default value is
    /// never hidden silently. Empty when everything is at its default.
    static func advancedOptionsSummary(
        expectedSHA256: String,
        priority: Int,
        maximumParallelRequests: Int,
        defaultParallelRequests: Int
    ) -> [String] {
        var parts: [String] = []
        if maximumParallelRequests != defaultParallelRequests {
            parts.append(String(localized: "并行 \(maximumParallelRequests)"))
        }
        if priority > 0 {
            parts.append(String(localized: "优先级 高"))
        } else if priority < 0 {
            parts.append(String(localized: "优先级 低"))
        }
        if !expectedSHA256.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(String(localized: "已填 SHA-256"))
        }
        return parts
    }

    /// One candidate for the window's single status line.
    struct Hint: Equatable, Sendable {
        enum Severity: Int, Comparable, Sendable {
            case info
            case warning
            case error

            static func < (lhs: Severity, rhs: Severity) -> Bool {
                lhs.rawValue < rhs.rawValue
            }
        }

        let severity: Severity
        let text: String
        let systemImage: String
        /// Informational hint with a positive outcome (rendered in the
        /// success tone instead of secondary).
        var isPositive = false
        /// Shows a small spinner instead of the symbol.
        var showsProgress = false
        /// The error that may offer the "download as plain file" fallback.
        var offersDirectFallback = false
    }

    /// The hint shown on the single status line: highest severity first
    /// (error, then warning, then info); among equal severity the earlier
    /// candidate wins, so callers pass candidates in their preferred order.
    static func primaryHint(from hints: [Hint]) -> Hint? {
        var best: Hint?
        for hint in hints where best.map({ hint.severity > $0.severity }) ?? true {
            best = hint
        }
        return best
    }
}

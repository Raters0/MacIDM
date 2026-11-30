import Foundation
import IDMEngine

/// Remembered-quality matching and quality-picker metadata slots.
/// Pure functions so the selection rule is covered by unit tests.
enum QualityPreference {
    /// Vertical resolution for an option: explicit `height` first, falling
    /// back to a leading `<height>p` token in the unified label so options
    /// arriving from the browser extension participate in preference matching.
    static func effectiveHeight(for option: DownloadMediaOption) -> Int? {
        if let height = option.height, height > 0 { return height }
        let firstToken =
            option.label
            .split(separator: "·", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        switch firstToken {
        case "8k": return 4320
        case "4k": return 2160
        case "2k": return 1440
        default: break
        }
        if let height = firstToken.split(separator: "×", omittingEmptySubsequences: false).last,
            firstToken.contains("×"), let parsed = Int(height), parsed > 0
        {
            return parsed
        }
        guard firstToken.hasSuffix("p"),
            let parsed = Int(firstToken.dropLast()),
            parsed > 0
        else { return nil }
        return parsed
    }

    /// Picks the option matching a remembered vertical resolution: exact
    /// height first, then the highest option at or below the preference
    /// (never silently exceed the user's size expectation), and only when
    /// every option is taller, the lowest one. Options without a height
    /// (audio-only, direct files) never match. nil keeps the caller's default.
    static func preferredOptionID(
        in options: [DownloadMediaOption],
        preferredHeight: Int?
    ) -> String? {
        guard let preferredHeight, preferredHeight > 0 else { return nil }
        let candidates: [(option: DownloadMediaOption, height: Int)] = options.compactMap {
            guard let height = effectiveHeight(for: $0) else { return nil }
            return ($0, height)
        }
        guard !candidates.isEmpty else { return nil }
        if let exact = candidates.first(where: { $0.height == preferredHeight }) {
            return exact.option.id
        }
        let atOrBelow = candidates.filter { $0.height <= preferredHeight }
        if let best = atOrBelow.max(by: { $0.height < $1.height }) {
            return best.option.id
        }
        return candidates.min(by: { $0.height < $1.height })?.option.id
    }

    /// Second-line slots for a quality-picker row. The label grammar already
    /// carries resolution, frame rate, codec family and bitrate; this line
    /// adds only what the grammar excludes: size and segment count. When
    /// neither exists (page-discovered direct files), the filename keeps
    /// otherwise identical rows distinguishable.
    static func metadataSlots(for option: DownloadMediaOption) -> [String] {
        var slots: [String] = []
        if let size = option.estimatedSize {
            let isEstimate =
                !option.sizeProbed
                && (option.sourceKind == .hls || option.sourceKind == .dash
                    || option.backend == .youtubeExtractor)
            slots.append(
                isEstimate
                    ? String(localized: "约 \(DisplayFormatting.byteCount(size))")
                    : DisplayFormatting.byteCount(size)
            )
        }
        if let count = option.segmentCount, count > 0 {
            slots.append(String(localized: "\(count) 段"))
        }
        if slots.isEmpty {
            slots.append(option.filename)
        }
        return slots
    }
}

import Foundation
import IDMEngine
import XCTest

@testable import MacIDMApp

/// Remembered-quality matching and picker metadata slots. The matcher is the
/// production rule behind the confirmation window's auto-selection; the
/// slots are the second line of every quality row.
final class QualityPreferenceTests: XCTestCase {
    private func option(
        height: Int?,
        label: String = "variant",
        size: Int64? = nil,
        segments: Int? = nil,
        kind: DownloadSourceKind = .hls,
        probed: Bool = false
    ) -> DownloadMediaOption {
        DownloadMediaOption(
            url: URL(string: "https://media.example.test/\(label).m3u8")!,
            sourceKind: kind,
            filename: "\(label).mp4",
            label: label,
            estimatedSize: size,
            height: height,
            segmentCount: segments,
            sizeProbed: probed
        )
    }

    func testExactHeightMatchWins() {
        let options = [option(height: 1080, label: "a"), option(height: 720, label: "b")]
        XCTAssertEqual(
            QualityPreference.preferredOptionID(in: options, preferredHeight: 720),
            options[1].id
        )
    }

    func testFallsBackToHighestAtOrBelowPreference() {
        let options = [
            option(height: 2160, label: "a"), option(height: 1080, label: "b"),
            option(height: 480, label: "c"),
        ]
        // 1440p remembered but unavailable: never silently exceed it.
        XCTAssertEqual(
            QualityPreference.preferredOptionID(in: options, preferredHeight: 1440),
            options[1].id
        )
    }

    func testAllTallerThanPreferencePicksLowest() {
        let options = [option(height: 2160, label: "a"), option(height: 1080, label: "b")]
        XCTAssertEqual(
            QualityPreference.preferredOptionID(in: options, preferredHeight: 720),
            options[1].id
        )
    }

    func testOptionsWithoutHeightNeverMatch() {
        let options = [option(height: nil, label: "audio")]
        XCTAssertNil(QualityPreference.preferredOptionID(in: options, preferredHeight: 1080))
        XCTAssertNil(QualityPreference.preferredOptionID(in: [], preferredHeight: 1080))
        XCTAssertNil(
            QualityPreference.preferredOptionID(
                in: [option(height: 1080)], preferredHeight: nil))
    }

    func testEffectiveHeightFallsBackToUnifiedLabelToken() {
        let fromExtension = [
            option(height: nil, label: "1080p · 60fps · H.264"),
            option(height: nil, label: "720p · H.264"),
        ]
        XCTAssertEqual(
            QualityPreference.preferredOptionID(in: fromExtension, preferredHeight: 720),
            fromExtension[1].id
        )
        XCTAssertEqual(QualityPreference.effectiveHeight(for: option(height: nil, label: "4K · H.264")), 2160)
        XCTAssertEqual(QualityPreference.effectiveHeight(for: option(height: nil, label: "1080P · H.264")), 1080)
        XCTAssertEqual(QualityPreference.effectiveHeight(for: option(height: nil, label: "960×540 · H.264")), 540)
    }

    func testMetadataSlotsMarkStreamEstimatesAndShowSegments() {
        let estimated = option(height: 1080, size: 1_000_000, segments: 42)
        let slots = QualityPreference.metadataSlots(for: estimated)
        XCTAssertEqual(slots.count, 2)
        XCTAssertTrue(slots[0].hasPrefix("约 ") || slots[0].hasPrefix("~"))
        XCTAssertTrue(slots[1].contains("42"))
    }

    func testMetadataSlotsShowProbedSizeWithoutEstimateMarker() {
        let probed = option(height: 1080, size: 1_000_000, kind: .http, probed: true)
        let slots = QualityPreference.metadataSlots(for: probed)
        XCTAssertFalse(slots[0].hasPrefix("约"))
        XCTAssertFalse(slots[0].hasPrefix("~"))
    }

    func testMetadataSlotsFallBackToFilenameWhenSizeAndSegmentsMissing() {
        let plain = option(height: nil, label: "candidate", kind: .http)
        XCTAssertEqual(QualityPreference.metadataSlots(for: plain), ["candidate.mp4"])
    }
}

import Foundation
import XCTest

@testable import IDMEngine

/// Quality-picker metadata: FRAME-RATE / frameRate parsing and segment-count
/// exposure through the inspectors. The confirmation window shows these
/// slots only when the source actually provides them.
final class MediaVariantMetadataTests: XCTestCase {
    private let base = URL(string: "https://media.example.test/vod/")!

    private let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028",FRAME-RATE=29.970
        1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720,CODECS="avc1.64001f",FRAME-RATE=59.940
        720.m3u8
        """

    private let mediaPlaylist = """
        #EXTM3U
        #EXT-X-TARGETDURATION:4
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:4.0,
        seg1.ts
        #EXTINF:4.0,
        seg2.ts
        #EXTINF:4.0,
        seg3.ts
        #EXT-X-ENDLIST
        """

    private let dashManifest = """
        <MPD xmlns="urn:mpeg:dash:schema:mpd:2011" type="static" mediaPresentationDuration="PT6S">
          <Period>
            <AdaptationSet contentType="video" mimeType="video/mp4" frameRate="30000/1001">
              <Representation id="v1" bandwidth="1000000" width="1280" height="720" codecs="avc1.64001f">
                <SegmentTemplate timescale="1000" duration="3000" media="v-$Number$.m4s" initialization="v-init.m4s" startNumber="1"/>
              </Representation>
            </AdaptationSet>
            <AdaptationSet contentType="audio" mimeType="audio/mp4">
              <Representation id="a1" bandwidth="128000" codecs="mp4a.40.2">
                <SegmentTemplate timescale="1000" duration="6000" media="a-$Number$.m4s" initialization="a-init.m4s" startNumber="1"/>
              </Representation>
            </AdaptationSet>
          </Period>
        </MPD>
        """

    func testHLSMasterParsesFrameRateIntoVariantAndLabel() throws {
        let parsed = try HLSParser().parse(master, baseURL: base.appendingPathComponent("master.m3u8"))
        guard case .master(let playlist) = parsed else {
            return XCTFail("expected a master playlist")
        }
        XCTAssertEqual(playlist.variants.count, 2)
        XCTAssertEqual(playlist.variants[0].frameRate, 29.970)
        XCTAssertEqual(playlist.variants[1].frameRate, 59.940)
    }

    func testHLSInspectorReportsSegmentCountOnlyForTheProbedVariant() async throws {
        let masterURL = base.appendingPathComponent("master.m3u8")
        let client = MetadataClient(responses: [
            masterURL.absoluteString: HLSFetchResponse(
                data: Data(master.utf8), finalURL: masterURL),
            base.appendingPathComponent("1080.m3u8").absoluteString: HLSFetchResponse(
                data: Data(mediaPlaylist.utf8),
                finalURL: base.appendingPathComponent("1080.m3u8")),
        ])
        let inspection = try await HLSMediaInspector(client: client).inspect(
            url: masterURL, requestContext: nil, mediaKind: .hls
        )
        XCTAssertEqual(inspection.variants.count, 2)
        // Sorted by height: 1080p first. The probed duration is shared for size estimation.
        XCTAssertEqual(inspection.variants[0].height, 1080)
        XCTAssertEqual(inspection.variants[0].frameRate, 29.970)
        XCTAssertEqual(inspection.variants[1].frameRate, 59.940)
        XCTAssertEqual(inspection.variants[0].segmentCount, 3)
        XCTAssertNil(inspection.variants[1].segmentCount)
        XCTAssertTrue(inspection.variants.allSatisfy { $0.duration == 12 })
        XCTAssertTrue(inspection.variants[0].label.contains("30fps"))
        XCTAssertTrue(inspection.variants[1].label.contains("60fps"))
    }

    func testHLSMediaPlaylistInspectionExposesExactSegmentCount() async throws {
        let url = base.appendingPathComponent("index.m3u8")
        let client = MetadataClient(responses: [
            url.absoluteString: HLSFetchResponse(data: Data(mediaPlaylist.utf8), finalURL: url)
        ])
        let inspection = try await HLSMediaInspector(client: client).inspect(
            url: url, requestContext: nil, mediaKind: .hls
        )
        XCTAssertEqual(inspection.variants.count, 1)
        XCTAssertEqual(inspection.variants[0].segmentCount, 3)
        XCTAssertEqual(inspection.variants[0].duration, 12)
    }

    func testDASHInspectorParsesFractionFrameRateAndMergedSegmentCount() async throws {
        let url = base.appendingPathComponent("manifest.mpd")
        let client = MetadataClient(responses: [
            url.absoluteString: HLSFetchResponse(data: Data(dashManifest.utf8), finalURL: url)
        ])
        let inspection = try await DASHMediaInspector(client: client).inspect(
            url: url, requestContext: nil, mediaKind: .dash
        )
        let variant = try XCTUnwrap(inspection.variants.first)
        XCTAssertEqual(variant.frameRate ?? 0, 30000.0 / 1001.0, accuracy: 0.001)
        // 2 video segments (6s / 3s) + 1 audio segment (6s / 6s).
        XCTAssertEqual(variant.segmentCount, 3)
        XCTAssertTrue(variant.label.contains("30fps"))
    }

    func testDASHFrameRateAcceptsIntegerAndRejectsMalformedValues() throws {
        let integer = dashManifest.replacingOccurrences(
            of: "frameRate=\"30000/1001\"", with: "frameRate=\"25\"")
        let parsed = try DASHParser().parse(integer, baseURL: base)
        XCTAssertEqual(parsed.videoRepresentations.first?.frameRate, 25)

        for malformed in ["abc", "0", "1/0", "", "1//2", "25/", "1e308/1e-308"] {
            let text = dashManifest.replacingOccurrences(
                of: "frameRate=\"30000/1001\"", with: "frameRate=\"\(malformed)\"")
            let manifest = try DASHParser().parse(text, baseURL: base)
            XCTAssertNil(manifest.videoRepresentations.first?.frameRate, "value: \(malformed)")
        }
    }

    func testOutOfRangeFrameRateDoesNotCrashLabelFormatting() {
        for fps in [Double.infinity, Double.nan, 1e30, 0.1] {
            XCTAssertEqual(
                MediaVariantLabel.format(width: nil, height: 720, fps: fps, codecs: nil, bandwidth: nil), "720p")
        }
    }
}

private actor MetadataClient: HLSResourceClient {
    let responses: [String: HLSFetchResponse]

    init(responses: [String: HLSFetchResponse]) {
        self.responses = responses
    }

    func fetch(_ request: HLSFetchRequest) async throws -> HLSFetchResponse {
        guard let response = responses[request.url.absoluteString] else {
            throw IDMError.httpStatus(404)
        }
        return response
    }
}

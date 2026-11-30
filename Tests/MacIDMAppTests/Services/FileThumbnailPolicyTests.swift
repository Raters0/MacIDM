import XCTest

@testable import MacIDMApp

final class FileThumbnailPolicyTests: XCTestCase {
    func testOnlyCompletedTasksWithAnExistingFileRequestAThumbnail() {
        let completed = makeTask(status: .completed)
        XCTAssertEqual(
            FileThumbnailPolicy.requestURL(for: completed, fileExists: { _ in true }),
            URL(fileURLWithPath: completed.destinationPath)
        )
        XCTAssertNil(FileThumbnailPolicy.requestURL(for: completed, fileExists: { _ in false }))
        XCTAssertNil(FileThumbnailPolicy.requestURL(for: makeTask(status: .running), fileExists: { _ in true }))
        XCTAssertNil(FileThumbnailPolicy.requestURL(for: makeTask(status: .failed), fileExists: { _ in true }))
    }

    func testCompletedTaskFlaggedAsMissingKeepsTheBadge() {
        // Counterexample: the transient missing flag wins even when a file
        // with the same path appears to exist.
        var task = makeTask(status: .completed)
        task.fileMissing = true
        XCTAssertNil(FileThumbnailPolicy.requestURL(for: task, fileExists: { _ in true }))
    }

    func testCacheKeyIsStableForTheSameFileVersionAndSize() {
        let date = Date(timeIntervalSinceReferenceDate: 1_000)
        XCTAssertEqual(
            FileThumbnailPolicy.cacheKey(path: "/a/b.png", modificationDate: date, pointSize: 44, scale: 2),
            FileThumbnailPolicy.cacheKey(path: "/a/b.png", modificationDate: date, pointSize: 44, scale: 2)
        )
    }

    func testCacheKeyChangesWithPathModificationDateAndPixelSize() {
        let date = Date(timeIntervalSinceReferenceDate: 1_000)
        let base = FileThumbnailPolicy.cacheKey(path: "/a/b.png", modificationDate: date, pointSize: 44, scale: 2)
        let keys = [
            FileThumbnailPolicy.cacheKey(path: "/a/c.png", modificationDate: date, pointSize: 44, scale: 2),
            FileThumbnailPolicy.cacheKey(
                path: "/a/b.png",
                modificationDate: date.addingTimeInterval(1),
                pointSize: 44,
                scale: 2
            ),
            FileThumbnailPolicy.cacheKey(path: "/a/b.png", modificationDate: nil, pointSize: 44, scale: 2),
            FileThumbnailPolicy.cacheKey(path: "/a/b.png", modificationDate: date, pointSize: 44, scale: 1),
            FileThumbnailPolicy.cacheKey(path: "/a/b.png", modificationDate: date, pointSize: 32, scale: 2),
        ]
        for key in keys {
            XCTAssertNotEqual(key, base)
        }
    }

    private func makeTask(status: AppTaskStatus) -> AppTask {
        AppTask(
            id: UUID(),
            sourceURL: "https://example.com/image.png",
            destinationPath: "/tmp/macidm-thumbnail-\(UUID().uuidString).png",
            maximumParallelRequests: 8,
            expectedSHA256: nil,
            browserClientID: nil,
            browserSubmissionType: nil,
            browserSubmissionKey: nil,
            createdAt: Date(),
            updatedAt: Date(),
            status: status,
            receivedBytes: 0,
            totalBytes: nil,
            bytesPerSecond: 0,
            speedHistory: [],
            sha256: nil,
            verification: nil,
            errorCode: nil,
            errorMessage: nil,
            segments: []
        )
    }
}

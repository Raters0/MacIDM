import Darwin
import Foundation

/// Marks a published download the way a browser does (product-spec §3,
/// technical-spec §3.9): a Gatekeeper quarantine record of type web
/// download, and the Finder "Where from" (`kMDItemWhereFroms`) list.
///
/// Only sanitized http(s) URLs are written: credentials, query and fragment
/// are stripped because signed tokens live there, and no cookie or
/// authorization material is ever passed in. Applying the metadata is best
/// effort; callers log the returned failures and never fail the download.
public enum DownloadProvenanceMetadata {
    public static let agentName = "MacIDM"
    public static let whereFromsAttributeName = "com.apple.metadata:kMDItemWhereFroms"

    /// LaunchServices quarantine dictionary keys and the web-download type.
    /// The literal values equal `kLSQuarantineTypeKey`,
    /// `kLSQuarantineTypeWebDownload`, `kLSQuarantineAgentNameKey`,
    /// `kLSQuarantineDataURLKey` and `kLSQuarantineOriginURLKey`.
    public enum QuarantineKey {
        public static let type = "LSQuarantineType"
        public static let typeWebDownload = "LSQuarantineTypeWebDownload"
        public static let agentName = "LSQuarantineAgentName"
        public static let dataURL = "LSQuarantineDataURL"
        public static let originURL = "LSQuarantineOriginURL"
    }

    /// Which attribute could not be written; carries no URL or path.
    public enum Failure: String, Sendable, Equatable {
        case quarantine
        case whereFroms
    }

    /// Sanitized form of `raw` suitable for on-disk provenance, or nil when
    /// the URL is not an absolute http(s) URL with a host.
    public static func sanitizedURL(_ raw: String?) -> String? {
        guard let raw,
            var components = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = components.host, !host.isEmpty
        else { return nil }
        components.scheme = scheme
        guard let normalized = components.string else { return nil }
        return DownloadURLPolicy.redactedForStorage(normalized)
    }

    /// Ordered, de-duplicated `[download URL, referrer/page URL]` list.
    /// Invalid entries are dropped; the result may be empty.
    public static func whereFroms(downloadURL: String?, referrerURL: String?) -> [String] {
        var result: [String] = []
        for candidate in [downloadURL, referrerURL] {
            if let value = sanitizedURL(candidate), !result.contains(value) {
                result.append(value)
            }
        }
        return result
    }

    /// Binary property-list encoding of the "Where from" string array, as
    /// Finder and Spotlight read it. Nil for an empty list.
    public static func whereFromsPayload(_ urls: [String]) -> Data? {
        guard !urls.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: urls, format: .binary, options: 0)
    }

    /// Quarantine dictionary for `URLResourceValues.quarantineProperties`.
    /// The data URL is the sanitized download URL and the origin URL the
    /// sanitized referrer/page URL, each only when available.
    public static func quarantineProperties(downloadURL: String?, referrerURL: String?) -> [String: Any] {
        var properties: [String: Any] = [
            QuarantineKey.type: QuarantineKey.typeWebDownload,
            QuarantineKey.agentName: agentName,
        ]
        if let data = sanitizedURL(downloadURL).flatMap(URL.init(string:)) {
            properties[QuarantineKey.dataURL] = data
        }
        if let origin = sanitizedURL(referrerURL).flatMap(URL.init(string:)) {
            properties[QuarantineKey.originURL] = origin
        }
        return properties
    }

    /// Writes both attributes to the published file. Returns the attributes
    /// that could not be written so the caller can log them; never throws.
    @discardableResult
    public static func apply(to fileURL: URL, downloadURL: String?, referrerURL: String?) -> [Failure] {
        var failures: [Failure] = []
        var target = fileURL
        var values = URLResourceValues()
        values.quarantineProperties = quarantineProperties(downloadURL: downloadURL, referrerURL: referrerURL)
        do {
            try target.setResourceValues(values)
        } catch {
            failures.append(.quarantine)
        }
        if let payload = whereFromsPayload(whereFroms(downloadURL: downloadURL, referrerURL: referrerURL)) {
            let status = payload.withUnsafeBytes { buffer in
                setxattr(fileURL.path, whereFromsAttributeName, buffer.baseAddress, buffer.count, 0, 0)
            }
            if status != 0 {
                failures.append(.whereFroms)
            }
        }
        return failures
    }
}

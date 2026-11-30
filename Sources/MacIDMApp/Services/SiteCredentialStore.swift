import Foundation
import IDMEngine

struct SiteCredential: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var host: String
    var directoryPath: String
    var username: String
    var createdAt: Date
    var updatedAt: Date

    var scopeTitle: String {
        host + (directoryPath == "/" ? "" : directoryPath)
    }

    func matches(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let urlHost = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")),
            urlHost == host
        else { return false }
        let path = url.path.isEmpty ? "/" : url.path
        if directoryPath == "/" { return true }
        guard !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            return false
        }
        return path == directoryPath || path.hasPrefix(directoryPath + "/")
    }
}

protocol SiteCredentialSecretStoring: Sendable {
    func save(username: String, password: String) throws
    func loadPassword(username: String) -> String?
    func delete(username: String)
}

extension KeychainCredentialStore: SiteCredentialSecretStoring {}

enum SiteCredentialStoreError: LocalizedError {
    case invalidHost
    case invalidDirectory
    case invalidUsername
    case emptyPassword
    case duplicate
    case credentialUnavailable
    case secretStorage(String)
    case persistence(String)

    var errorDescription: String? {
        switch self {
        case .invalidHost:
            String(localized: "站点主机无效。请输入 example.com 这样的主机名，不要包含协议或路径。")
        case .invalidDirectory:
            String(localized: "目录无效。请输入以 / 开头、不含 ? 或 # 的目录。")
        case .invalidUsername:
            String(localized: "用户名不能为空，且不能包含冒号或控制字符。")
        case .emptyPassword:
            String(localized: "新账号需要输入密码。")
        case .duplicate:
            String(localized: "同一站点、目录和用户名的账号已存在。")
        case .credentialUnavailable:
            String(localized: "所选站点账号不存在，或不适用于这个下载地址。")
        case .secretStorage(let message), .persistence(let message):
            message
        }
    }
}

@MainActor
final class SiteCredentialStore: ObservableObject {
    @Published private(set) var credentials: [SiteCredential] = []

    private let fileURL: URL
    private let secrets: any SiteCredentialSecretStoring

    init(
        directory: URL? = nil,
        secrets: any SiteCredentialSecretStoring = KeychainCredentialStore.PresetService.siteLogin
    ) {
        fileURL = (directory ?? AppSupportPaths.supportDirectory())
            .appendingPathComponent("site-credentials.json")
        self.secrets = secrets
        load()
    }

    func bestMatch(for url: URL) -> SiteCredential? {
        credentials
            .filter { $0.matches(url) }
            .sorted {
                if $0.directoryPath.count != $1.directoryPath.count {
                    return $0.directoryPath.count > $1.directoryPath.count
                }
                return $0.updatedAt > $1.updatedAt
            }
            .first
    }

    func credential(id: UUID, for url: URL) -> SiteCredential? {
        credentials.first { $0.id == id && $0.matches(url) }
    }

    @discardableResult
    func save(
        host rawHost: String,
        directoryPath rawPath: String,
        username rawUsername: String,
        password: String,
        editingID: UUID? = nil
    ) throws -> SiteCredential {
        guard let host = Self.normalizedHost(rawHost) else {
            throw SiteCredentialStoreError.invalidHost
        }
        guard let directoryPath = Self.normalizedDirectoryPath(rawPath) else {
            throw SiteCredentialStoreError.invalidDirectory
        }
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, username.utf8.count <= 256,
            !username.contains(":"),
            !username.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw SiteCredentialStoreError.invalidUsername }
        if password.isEmpty,
            editingID.flatMap({ id in credentials.first { $0.id == id } }) == nil
        {
            throw SiteCredentialStoreError.emptyPassword
        }
        if credentials.contains(where: {
            $0.id != editingID && $0.host == host && $0.directoryPath == directoryPath
                && $0.username.caseInsensitiveCompare(username) == .orderedSame
        }) {
            throw SiteCredentialStoreError.duplicate
        }

        let now = Date()
        let existing = editingID.flatMap { id in credentials.first { $0.id == id } }
        if editingID != nil, existing == nil {
            throw SiteCredentialStoreError.credentialUnavailable
        }
        let credential = SiteCredential(
            id: existing?.id ?? UUID(),
            host: host,
            directoryPath: directoryPath,
            username: username,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )
        let previousPassword =
            password.isEmpty
            ? nil : existing.flatMap { _ in secrets.loadPassword(username: credential.id.uuidString) }
        if !password.isEmpty {
            do {
                try secrets.save(username: credential.id.uuidString, password: password)
            } catch {
                throw SiteCredentialStoreError.secretStorage(error.localizedDescription)
            }
        }
        credentials.removeAll { $0.id == credential.id }
        credentials.append(credential)
        sort()
        do {
            try persist()
        } catch {
            if !password.isEmpty {
                if let previousPassword {
                    try? secrets.save(username: credential.id.uuidString, password: previousPassword)
                } else {
                    secrets.delete(username: credential.id.uuidString)
                }
            }
            credentials.removeAll { $0.id == credential.id }
            if let existing { credentials.append(existing) }
            sort()
            throw error
        }
        return credential
    }

    func delete(id: UUID) throws {
        guard let index = credentials.firstIndex(where: { $0.id == id }) else { return }
        let removed = credentials.remove(at: index)
        do {
            try persist()
        } catch {
            credentials.insert(removed, at: index)
            throw error
        }
        secrets.delete(username: id.uuidString)
    }

    func requestContext(
        for url: URL,
        credentialID: UUID?,
        existing: DownloadRequestContext?
    ) -> DownloadRequestContext {
        let authorization = credentialID.flatMap { id -> String? in
            guard let credential = credential(id: id, for: url),
                let password = secrets.loadPassword(username: id.uuidString)
            else { return nil }
            let value = "\(credential.username):\(password)"
            return "Basic " + Data(value.utf8).base64EncodedString()
        }
        return DownloadRequestContext(
            cookie: existing?.cookie,
            referer: existing?.referer,
            userAgent: existing?.userAgent,
            authorization: authorization,
            authorizationOriginURL: url
        )
    }

    static func normalizedHost(_ raw: String) -> String? {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !host.isEmpty, host.utf8.count <= 253,
            host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
        else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") && !$0.hasSuffix("-") })
        else { return nil }
        return host
    }

    static func normalizedDirectoryPath(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? "/" : trimmed
        guard value.hasPrefix("/"), value.utf8.count <= 2_048,
            !value.contains("?"), !value.contains("#"), !value.contains("\\"),
            !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        if value.count > 1, value.hasSuffix("/") {
            return String(value.dropLast())
        }
        return value
    }

    private func sort() {
        credentials.sort {
            if $0.host != $1.host { return $0.host < $1.host }
            if $0.directoryPath != $1.directoryPath {
                return $0.directoryPath < $1.directoryPath
            }
            return $0.username.localizedCaseInsensitiveCompare($1.username) == .orderedAscending
        }
    }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: fileURL),
            let decoded = try? decoder.decode([SiteCredential].self, from: data)
        else { return }
        credentials = decoded.filter {
            Self.normalizedHost($0.host) == $0.host
                && Self.normalizedDirectoryPath($0.directoryPath) == $0.directoryPath
                && !$0.username.isEmpty
        }
        sort()
    }

    private func persist() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(credentials)
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try data.write(to: fileURL, options: .atomic)
            _ = chmod(fileURL.path, mode_t(0o600))
        } catch {
            throw SiteCredentialStoreError.persistence(error.localizedDescription)
        }
    }
}

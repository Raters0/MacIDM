import Foundation
import IDMEngine
import MacIDMBridge

/// Credentials and the editable draft remain in memory until user confirmation.
struct PendingInteractiveTakeover {
    let request: MessageRequest
    let clientID: String
    let secret: Data
    let expiresAt: Date
}

struct PreparedInteractiveTakeover {
    let draftID: String
    let request: DownloadRequest
    let siteCredentialID: UUID?
    let probedSize: Int64?

    fileprivate init(draftID: String, request: DownloadRequest, siteCredentialID: UUID?, probedSize: Int64?) {
        self.draftID = draftID
        self.request = request
        self.siteCredentialID = siteCredentialID
        self.probedSize = probedSize
    }
}

extension AppModel {
    func prepareInteractiveTakeover(
        _ draftID: String, request: DownloadRequest, siteCredentialID: UUID?
    ) async throws -> PreparedInteractiveTakeover {
        _ = try validatedInteractiveTakeover(draftID)
        var probedSize: Int64?
        if request.sourceKind == .http, request.backend == .native {
            let suppliedContext = request.requestContext
            let hasContext =
                suppliedContext?.cookie != nil || suppliedContext?.referer != nil
                || suppliedContext?.userAgent != nil
            let probeRequest = DownloadRequest(
                url: request.url,
                // The HTTP probe writes no file. Category routing can create the actual destination later.
                destination: FileManager.default.temporaryDirectory.appendingPathComponent("macidm-takeover-probe"),
                maximumParallelRequests: request.maximumParallelRequests,
                requestContext: downloadRequestContext(
                    for: request.url, siteCredentialID: siteCredentialID, existing: hasContext ? suppliedContext : nil
                )
            )
            do {
                probedSize = try await browserProbe(probeRequest).size
            } catch {
                _ = try validatedInteractiveTakeover(draftID)
                let detail: String
                if case IDMError.httpStatus(let status) = error {
                    detail = "HTTP \(status)"
                } else {
                    detail = "Resource probe failed"
                }
                takeoverLog?.append(event: "probeRejected", taskID: nil, detail: detail)
                cancelInteractiveTakeoverDraft(draftID)
                throw BrowserTakeoverError.resourceUnavailable
            }
        }
        // Chrome may have abandoned the paused download during the probe.
        _ = try validatedInteractiveTakeover(draftID)
        return PreparedInteractiveTakeover(
            draftID: draftID, request: request, siteCredentialID: siteCredentialID, probedSize: probedSize
        )
    }

    func validatedInteractiveTakeover(_ key: String) throws -> PendingInteractiveTakeover {
        guard let pending = pendingInteractiveTakeovers[key], pending.expiresAt > Date(),
            let browserID = pending.request.payload["browserDownloadId"]?.intValue,
            !abandonedTakeovers.contains(where: {
                $0.matches(
                    clientID: pending.clientID, idempotencyKey: pending.request.idempotencyKey,
                    browserDownloadID: browserID)
            }),
            !browserTakeovers.contains(where: {
                $0.authenticatedClientID == pending.clientID && $0.idempotencyKey == pending.request.idempotencyKey
            })
        else { throw BrowserTakeoverError.abandoned }
        return pending
    }

    func cancelInteractiveTakeoverDraft(_ key: String?) {
        guard let key, let pending = pendingInteractiveTakeovers.removeValue(forKey: key) else { return }
        // Closing a successfully submitted window must not cancel its ready task.
        guard
            !browserTakeovers.contains(where: {
                $0.authenticatedClientID == pending.clientID && $0.idempotencyKey == pending.request.idempotencyKey
            }), let browserID = pending.request.payload["browserDownloadId"]?.intValue
        else { return }
        rememberAbandonedTakeover(
            clientID: pending.clientID, idempotencyKey: pending.request.idempotencyKey, browserDownloadID: browserID
        )
        persistBrowserTakeoversOrPresentError()
    }

    /// Records which dismissal outcome the confirmation UI chose for a draft,
    /// so the next interactive poll can tell the extension whether to cancel
    /// the paused browser download or hand control back to the browser.
    func rememberInteractiveCancelOutcome(cancelBrowser: Bool, for key: String?) {
        guard let key else { return }
        interactiveCancelOutcomes[key] = cancelBrowser
    }

    func makeInteractiveTakeoverRecord(
        _ pending: PendingInteractiveTakeover, task: AppTask, startImmediately: Bool
    ) throws -> BrowserTakeoverRecord {
        guard let browserID = pending.request.payload["browserDownloadId"]?.intValue else {
            throw BrowserTakeoverError.abandoned
        }
        let destination = URL(fileURLWithPath: task.destinationPath)
        let reservation = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(task.id.uuidString).macidm.takeover")
        let token = TakeoverToken.make(
            secret: pending.secret, requestID: pending.request.requestId,
            browserDownloadID: browserID, taskID: task.id
        )
        try takeoverStore.reserve(path: reservation)
        return BrowserTakeoverRecord(
            authenticatedClientID: pending.clientID, idempotencyKey: pending.request.idempotencyKey,
            originalRequestID: pending.request.requestId, browserDownloadID: browserID, taskID: task.id,
            destinationPath: destination.path, reservationPath: reservation.path,
            tokenHash: TakeoverToken.hash(token), state: .appReady, updatedAt: Date(),
            startAfterTakeover: startImmediately
        )
    }
}

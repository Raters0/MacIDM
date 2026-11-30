import Foundation

/// Keeps the Mac from idle-sleeping and the App from being App-Napped while an
/// App-owned task is actively transferring or processing (product-spec §3,
/// technical-spec §3.5). Display sleep stays allowed: only idle *system* sleep
/// is blocked, so a long unattended download still lets the screen turn off.
/// The user can turn the behaviour off (`AppSettings.preventSleepDuringTransfers`,
/// default on); `AppModel` folds that setting into the reported boolean.
///
/// Exactly one `ProcessInfo` activity token is held at a time. Callers report
/// the "any active transfer" boolean only when it flips; repeated reports of
/// the same value are no-ops, so no token leaks across transitions.
@MainActor
final class TransferActivityAssertion {
    typealias BeginActivity = (ProcessInfo.ActivityOptions, String) -> any NSObjectProtocol
    typealias EndActivity = (any NSObjectProtocol) -> Void

    /// `.userInitiated` also opts the process out of App Nap; it deliberately
    /// excludes `.idleDisplaySleepDisabled`.
    static let activityOptions: ProcessInfo.ActivityOptions = [.idleSystemSleepDisabled, .userInitiated]
    static let reason = "MacIDM is downloading files"

    private let beginActivity: BeginActivity
    private let endActivity: EndActivity
    private var token: (any NSObjectProtocol)?

    var isHolding: Bool { token != nil }

    init(
        beginActivity: @escaping BeginActivity = { options, reason in
            ProcessInfo.processInfo.beginActivity(options: options, reason: reason)
        },
        endActivity: @escaping EndActivity = { token in
            ProcessInfo.processInfo.endActivity(token)
        }
    ) {
        self.beginActivity = beginActivity
        self.endActivity = endActivity
    }

    /// Statuses during which bytes move or a local pipeline step (probe,
    /// remux, verification, a pause/cancel being honored) is still running.
    /// Queued, paused, failed and completed tasks do not keep the Mac awake.
    nonisolated static func keepsSystemAwake(_ status: AppTaskStatus) -> Bool {
        status.isActive
    }

    /// Pure decision: hold the assertion while at least one App-owned task is
    /// active. CLI-mirrored rows run in the CLI process, which is not covered.
    nonisolated static func shouldHold(for tasks: [AppTask]) -> Bool {
        tasks.contains { !$0.isCLIManaged && keepsSystemAwake($0.status) }
    }

    /// Pure decision combining the task state with the user's
    /// `preventSleepDuringTransfers` setting: with the setting off, no
    /// assertion is held even while tasks are active.
    nonisolated static func shouldHold(hasActiveTransfers: Bool, enabled: Bool) -> Bool {
        hasActiveTransfers && enabled
    }

    /// Acquires or releases the single token to match `hasActiveTransfers`.
    func update(hasActiveTransfers: Bool) {
        if hasActiveTransfers {
            guard token == nil else { return }
            token = beginActivity(Self.activityOptions, Self.reason)
            AppLogger.shared.info(.system, "Idle system sleep prevention acquired")
        } else if let current = token {
            endActivity(current)
            token = nil
            AppLogger.shared.info(.system, "Idle system sleep prevention released")
        }
    }
}

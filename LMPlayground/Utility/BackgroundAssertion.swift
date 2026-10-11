import Foundation
import UIKit

// MARK: background assertions
// Sync and wallet refresh write to the CloudKit-backed store, which lives in the
// shared app group. If iOS suspends the process while a write is in flight,
// RunningBoard kills it (0xdead10cc), so hold a background task assertion for
// the duration of the work.
//
// An assertion buys a finite window, not immunity. When the window runs out iOS
// calls the expiration handler, and if the assertion has not been handed back by
// the time that returns the process is killed anyway. So the handler's job is to
// unwind fast: let the caller report whatever it has, then end the assertion.
@MainActor
final class BackgroundAssertion {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private let onExpire: (@MainActor () -> Void)?

    private init(onExpire: (@MainActor () -> Void)?) {
        self.onExpire = onExpire
    }

    static func begin(_ name: String, onExpire: (@MainActor () -> Void)? = nil) -> BackgroundAssertion {
        let assertion = BackgroundAssertion(onExpire: onExpire)
        assertion.identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            // UIKit documents this handler as running on the main thread. The
            // assertion is captured strongly on purpose: UIKit releases the
            // handler once the task ends, so the capture lasts exactly as long
            // as it is needed and no longer.
            MainActor.assumeIsolated {
                assertion.onExpire?()
                assertion.end()
            }
        }
        return assertion
    }

    /// Idempotent, because both the expiration handler and the normal
    /// completion path call it and either can get there first.
    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}

/// Runs `work` while holding a background task assertion named `name`.
///
/// `onExpire` runs on the main thread if iOS reclaims the assertion before the
/// work finishes. It does not cancel `work` — cancellation would require an
/// escaping, `Sendable` closure, which the SwiftUI callers can't provide — so
/// treat it as a last chance to report a partial result, not as a stop signal.
func withBackgroundAssertion<T>(
    _ name: String,
    onExpire: (@MainActor () -> Void)? = nil,
    _ work: () async throws -> T
) async throws -> T {
    let assertion = await BackgroundAssertion.begin(name, onExpire: onExpire)
    do {
        let result = try await work()
        await assertion.end()
        return result
    } catch {
        await assertion.end()
        throw error
    }
}

/// Wraps a background-fetch completion handler so it runs at most once.
///
/// iOS treats a second call as a programmer error and never calling it burns the
/// app's background budget. With an expiration handler in play there is more than
/// one path to the call, so the guard is a flag rather than careful control flow.
@MainActor
final class OneShotCompletion {
    private var handler: ((UIBackgroundFetchResult) -> Void)?

    init(_ handler: @escaping (UIBackgroundFetchResult) -> Void) {
        self.handler = handler
    }

    func callAsFunction(_ result: UIBackgroundFetchResult) {
        guard let handler else { return }
        self.handler = nil
        handler(result)
    }
}

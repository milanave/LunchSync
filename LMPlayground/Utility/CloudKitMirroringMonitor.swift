import CoreData
import Foundation
import UIKit

// MARK: CloudKit mirroring coverage
// `BackgroundAssertion` covers work the app starts. It cannot cover the work
// CoreData starts on its own: `NSCloudKitMirroringDelegate` re-runs its setup
// request after events the app never sees — an iCloud account change, a schema
// migration on OS upgrade, recovery from a mirroring error — and that setup runs
// a metadata migration on its own dispatch queue. Crash 073 was killed with
// 0xdead10cc inside exactly that, 21 hours after launch, so the container had
// long since been built and every app-side assertion had long since been
// handed back.
//
// `NSPersistentCloudKitContainer` announces those runs through
// `eventChangedNotification`: one post when an event starts, another when it
// ends. Holding an assertion between the two is the only handle the app has on
// mirroring work it did not initiate.
final class CloudKitMirroringMonitor: @unchecked Sendable {
    static let shared = CloudKitMirroringMonitor()

    /// Guards `observer` only; the rest of the state is main-actor isolated.
    private let lock = NSLock()
    private var observer: (any NSObjectProtocol)?

    @MainActor private var inFlight: Set<UUID> = []
    @MainActor private var assertion: BackgroundAssertion?

    private init() {}

    /// Registers the observer, once, from any thread.
    ///
    /// Callable off the main actor on purpose: it has to run *before* the
    /// container is built, and the first touch of `Persistence.shared` can come
    /// from a background wake that is not main-actor isolated. Hopping to the
    /// main actor first would let `ModelContainer.init` win the race and post
    /// its setup event before anyone was listening.
    func startObserving() {
        lock.lock()
        defer { lock.unlock() }
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let event = notification.userInfo?[
                NSPersistentCloudKitContainer.eventNotificationUserInfoKey
            ] as? NSPersistentCloudKitContainer.Event else { return }
            // `queue: .main` is documented to deliver on the main thread.
            MainActor.assumeIsolated {
                CloudKitMirroringMonitor.shared.handle(event)
            }
        }
    }

    /// One assertion covers every in-flight event rather than one each, because
    /// what matters is whether the store is busy at all, not how busy.
    @MainActor
    private func handle(_ event: NSPersistentCloudKitContainer.Event) {
        // Setup, import and export all write to the same store and take the
        // same SQLite lock, so all three are worth covering.
        if event.endDate == nil {
            inFlight.insert(event.identifier)
        } else {
            inFlight.remove(event.identifier)
        }

        if inFlight.isEmpty {
            assertion?.end()
            assertion = nil
        } else if assertion == nil {
            assertion = BackgroundAssertion.begin("cloudKitMirroring") { [weak self] in
                // Out of time. Hand the assertion back so the process survives
                // long enough for CoreData to unwind, and forget the events it
                // was covering: re-arming for work iOS just declined to extend
                // is how the process gets killed instead. Mirroring that starts
                // later still gets a fresh assertion.
                self?.inFlight.removeAll()
                self?.assertion = nil
            }
        }
    }
}

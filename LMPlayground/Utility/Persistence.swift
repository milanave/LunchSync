import Foundation
import SwiftData

enum Persistence {
    static let schema = Schema([
        Item.self,
        Transaction.self,
        Account.self,
        Log.self,
        LMCategory.self,
        TrnCategory.self,
        TransactionHistory.self
    ])

    /// The one mirroring stack for this process.
    ///
    /// Building a CloudKit-backed `ModelContainer` stands up a fresh
    /// `NSCloudKitMirroringDelegate`, whose setup runs a metadata migration
    /// against the store in the shared app group. Doing that on a background
    /// wake is what got the process killed with 0xdead10cc: the migration was
    /// still inside `sqlite3_step` when RunningBoard suspended the app. A
    /// `static let` initializes lazily and exactly once, under the runtime's
    /// own lock, so concurrent first touches are safe and later callers get a
    /// container that is already set up.
    ///
    /// "Once" is not the same as "not on a background wake", though — it means
    /// on whichever wake touches it first. Callers on a background path still
    /// have to hold an assertion across the touch, and mirroring runs CoreData
    /// starts later are covered by `CloudKitMirroringMonitor`.
    static let shared: ModelContainer = {
        // Before the container exists, not after: mirroring setup starts during
        // `ModelContainer.init`, so an observer registered afterwards misses the
        // one event it most needs to cover.
        CloudKitMirroringMonitor.shared.startObserving()
        if let container = try? makeContainer() { return container }
        // Fall back to a local store if CloudKit or the App Group is unavailable.
        do {
            return try makeLocalContainer()
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    static func makeContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            cloudKitDatabase: .private("iCloud.com.littlebluebug.AppleCardSync")
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    static func makeLocalContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}




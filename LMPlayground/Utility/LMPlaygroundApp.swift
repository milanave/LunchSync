import SwiftUI
import SwiftData
import UserNotifications
import BackgroundTasks
import AppIntents
import CloudKit
import InAppSupport

extension Notification.Name {
    static let pendingTransactionsChanged = Notification.Name("pendingTransactionsChanged")
    /// Posted when the user taps a support-reply notification; MainView opens
    /// the Help & Feedback sheet.
    static let openHelpFeedback = Notification.Name("openHelpFeedback")
}



// MARK: UNUserNotificationCenterDelegate
class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    #if targetEnvironment(simulator)
        public var currentDeviceToken: String? = "sim219e67a3f4c0f8a3d6cb98e452a71cf03b3a1b6e8d59e0c4f73ac91d24f6b"
    #else
        public var currentDeviceToken: String?
    #endif
    
    func checkNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .denied, .ephemeral:
                // User has disabled notifications, unregister if we have a token
                if let token = self.currentDeviceToken {
                    Task {
                        await PushAPI.registerForPushNotifications(deviceToken: token, active: false)
                    }
                }
            default:
                break
            }
        }
    }
    
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // This is called when a notification arrives while app is in foreground
        // Explicitly specify we want to show the alert even in foreground
        completionHandler([.banner, .sound, .badge])
    }
    
    /// Set when a support-reply notification is tapped before MainView is on
    /// screen (cold launch from the notification); MainView consumes it on
    /// appear. Main-thread only.
    static var pendingOpenHelpFeedback = false

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // A tapped support reply opens Help & Feedback.
        if FeedbackService.isFeedbackPush(response.notification.request.content.userInfo) {
            DispatchQueue.main.async {
                Self.pendingOpenHelpFeedback = true
                NotificationCenter.default.post(name: .openHelpFeedback, object: nil)
            }
        }
        completionHandler()
    }
}

// MARK: CheckTransactionsIntent: AppIntent
struct CheckTransactionsIntent: AppIntent {
    static var title: LocalizedStringResource = "Check for Transactions"
    static var description: LocalizedStringResource = "Checks Wallet for new transactions"
    
    static var openAppWhenRun: Bool = false
    
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        // `openAppWhenRun` is false, so this runs in the background with the
        // same 0xdead10cc exposure as the silent-push path. The touch of
        // `Persistence.shared` goes inside the assertion too: it is lazy, so on
        // an intent that wakes a dead process it is what builds the CloudKit
        // container and starts mirroring setup.
        let pendingCount = try await withBackgroundAssertion("checkTransactionsIntent") {
            let context = Persistence.shared.mainContext
            let syncBroker = SyncBroker(context: context)

            return try await syncBroker.fetchTransactions(prefix: "SC", showAlert: true, skipSync: true) { progressMessage in
                print("Check Transactions Progress: \(progressMessage)")
            }
        }

        return .result(value: "Found \(pendingCount) new transactions")
    }
}

// MARK: SyncTransactionsIntent: AppIntent
struct SyncTransactionsIntent: AppIntent {
    static var title: LocalizedStringResource = "Sync Transactions"
    static var description: LocalizedStringResource = "Syncs pending transactions to Lunch Money"
    
    static var openAppWhenRun: Bool = false
    
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        // Background path, same as CheckTransactionsIntent: assertion first,
        // container touch inside it.
        _ = try await withBackgroundAssertion("syncTransactionsIntent") {
            let context = Persistence.shared.mainContext
            let syncBroker = SyncBroker(context: context)

            return try await syncBroker.fetchTransactions(prefix: "SC", showAlert: true) { progressMessage in
                print("Check Transactions Progress: \(progressMessage)")
            }
        }

        return .result(value: "Successfully synced transactions")
    }
}

// MARK: AppDelegate: NSObject, UIApplicationDelegat
class AppDelegate: NSObject, UIApplicationDelegate {
    let notificationDelegate = NotificationDelegate()
    
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable : Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        print("Received silent notification in background: \(userInfo)")

        // Support replies (chilltacular-api feedback server) ride their own
        // pushes. Handle them first and return: they must never start a
        // Wallet sync, which is what every other push here means (BN path).
        if FeedbackService.isFeedbackPush(userInfo) {
            let finish = OneShotCompletion(completionHandler)
            Task { @MainActor in
                await Self.handleFeedbackPush(userInfo)
                finish(.newData)
            }
            return
        }

        // This runs while the app is suspended-eligible, and the work below
        // writes to the CloudKit-backed store in the shared app group. Without
        // an assertion RunningBoard can suspend the process mid-write and kill
        // it with 0xdead10cc.
        let finish = OneShotCompletion(completionHandler)

        Task {
            do {
                try await withBackgroundAssertion("silentNotificationSync", onExpire: {
                    // Out of time. Report in and hand the assertion back now:
                    // the sync keeps running, but the process survives long
                    // enough for it to unwind instead of being killed holding
                    // the store's SQLite lock.
                    print("Silent notification sync ran out of background time")
                    finish(.newData)
                }) {
                    // Inside the assertion, not before it. `Persistence.shared`
                    // is lazy, so on a wake that finds the process dead this
                    // touch is what builds the CloudKit container and starts
                    // mirroring setup — the most lock-heavy step on this path,
                    // and the one in the 0xdead10cc stack.
                    let context = Persistence.shared.mainContext
                    let syncBroker = SyncBroker(context: context, logPrefix: "BN")
                    let appleWallet = AppleWallet()
                    appleWallet.logHandler = { [weak syncBroker] message, level in
                        syncBroker?.addLog(prefix: "BN", message: message, level: level)
                    }
                    let preFetchedWalletData = try await appleWallet.getPreFetchedWalletData(logPrefix: "BN")
                    _ = try await syncBroker.fetchTransactions(
                        prefix: "BN",
                        showAlert: true,
                        progress: { progressMessage in
                            //print("refreshWalletTransactions Progress: \(progressMessage)")
                        },
                        preFetchedWalletData: preFetchedWalletData
                    )
                }

                //finish(pendingCount > 0 ? .newData : .noData)
                finish(.newData) // send this all the time to try to get more executions
            } catch {
                print("Error processing silent notification: \(error)")
                finish(.failed)
            }
        }
    }
    
    
    /// Refreshes the feedback list, caches its unread count for every badge
    /// writer (MainView, SyncBroker in the app and the extension), and re-applies
    /// the icon badge. The push itself carries no badge: the app owns it.
    @MainActor
    private static func handleFeedbackPush(_ userInfo: [AnyHashable: Any]) async {
        let service = FeedbackService.shared
        guard await service.handleRemoteNotification(userInfo) else { return }
        // Same guard as MainView.storeFeedbackUnreadCount(): a failed refresh
        // must not wipe the cached count.
        guard service.hasLoadedOnce, service.lastError == nil else { return }
        let defaults = UserDefaults(suiteName: LMAPIVersion.appGroupSuiteName) ?? .standard
        defaults.set(service.unreadCount, forKey: SyncBroker.feedbackUnreadCountKey)
        // Touching the store may build the CloudKit container on a cold
        // background wake; keep the process alive while it does (0xdead10cc).
        try? await withBackgroundAssertion("feedbackPushBadge") {
            SyncBroker.applyAppBadge(context: Persistence.shared.mainContext)
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        print("didRegisterForRemoteNotificationsWithDeviceToken")

        // Support replies arrive as pushes from the feedback server, which
        // keeps its own token list (independent of Background Sync below).
        Task { @MainActor in
            #if DEBUG
            let environment: FeedbackPushEnvironment = .sandbox
            #else
            let environment: FeedbackPushEnvironment = .production
            #endif
            await FeedbackService.shared.registerPushToken(deviceToken, environment: environment)
        }

        let tokenParts = deviceToken.map { data in String(format: "%02.2hhx", data) }
        let token = tokenParts.joined()
        notificationDelegate.currentDeviceToken = token
        
        // Store the device token in AppStorage
        @AppStorage("deviceToken", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) var storedDeviceToken: String = ""
        storedDeviceToken = token
        
        @AppStorage("backgroundJobFrequency", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) var backgroundJobFrequency: Int = 1
        
        //print("Device Token: \(token) freq=\(backgroundJobFrequency)")
        
        // Register the token with your server if background jobs are enabled
                        let sharedDefaults = UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync") ?? UserDefaults.standard
                if sharedDefaults.bool(forKey: "enableBackgroundJob") {
            Task {
                await PushAPI.registerForPushNotifications(deviceToken: token, active: true, frequency: backgroundJobFrequency)
            }
        }
    }
     
    
    // Also add this to handle failures
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("Failed to register for remote notifications: \(error)")
    }
}

// MARK: LMPlaygroundApp: App
@main
struct LMPlaygroundApp: App {
    @State private var pendingCount: Int = 0
    @AppStorage("enableBackgroundJob", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var enableBackgroundJob = false
    @AppStorage("backgroundJobFrequency", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var backgroundJobFrequency: Int = 1
    
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    private static let supportIdentity = SupportIdentity(appGroup: "group.com.littlebluebug.AppleCardSync")

    init() {
        InAppSupport.configure(InAppSupportConfiguration(
            baseURL: "https://api.chilltacular.com",
            keyId: "ls1",
            secret: "884363ce2f2b016d31bc65aa95c2673bde2e0954d3eda065fa8359728dd3437c",
            appGroup: "group.com.littlebluebug.AppleCardSync",
            userIdProvider: { Self.supportIdentity.userId() },
            logAttachmentProvider: { await SupportLogs.attachment() },
            settingsExtras: nil,
            logsView: { SupportLogs.logsView() }
        ))
        SupportLogs.container = sharedModelContainer
        Self.adoptCloudKitSupportIdentity()

        BackgroundDeliveryMigration.runIfNeeded()

        // Set up notifications delegate first
        UNUserNotificationCenter.current().delegate = appDelegate.notificationDelegate
        
        // Then request authorization. Register for remote notifications on
        // every launch regardless of the answer and of Background Sync: the
        // token is how support replies reach the device, and with alerts off
        // the reply push still refreshes the badge in the background.
        Task {
            do {
                let granted = try await UNUserNotificationCenter.current()
                    .requestAuthorization(options: [.alert, .badge, .sound])
                if !granted {
                    print("Notification permission denied")
                }
            } catch {
                print("Error requesting notification permission: \(error)")
            }
            await MainActor.run {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        
        // Add notification center observer
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak appDelegate] _ in
            appDelegate?.notificationDelegate.checkNotificationStatus()
        }
    }
    
    // The store already syncs across a user's devices via CloudKit, so support
    // threads should follow them too. Until the record name resolves (or if
    // iCloud is unavailable) SupportIdentity falls back to its per-device UUID.
    private static func adoptCloudKitSupportIdentity() {
        Task.detached {
            let container = CKContainer(identifier: "iCloud.com.littlebluebug.AppleCardSync")
            guard let status = try? await container.accountStatus(), status == .available,
                  let recordID = try? await container.userRecordID() else { return }
            // The push token may already be registered under the per-device
            // fallback id (first launch); move it to the account id.
            if supportIdentity.setAccountUserId(recordID.recordName) {
                await FeedbackService.shared.reregisterPushToken()
            }
        }
    }

    // `Persistence.shared` owns the CloudKit-vs-local fallback; this adds the
    // one-time launch backfill, which stays on the launch path and off the
    // background-wake and App Intent paths.
    var sharedModelContainer: ModelContainer = {
        #if DEBUG
        // In-memory and seeded; never touches the CloudKit-mirrored store.
        if ScreenshotDemo.isActive { return ScreenshotDemo.makeContainer() }
        #endif
        let container = Persistence.shared
        Task { @MainActor in
            runTrnCategorySetupOnce(context: container.mainContext)
        }
        return container
    }()

    var body: some Scene {
        WindowGroup {
            RootContainerView(context: sharedModelContainer.mainContext, appDelegate: appDelegate)
                .modelContainer(sharedModelContainer)
            /*
                .onReceive(NotificationCenter.default.publisher(for: .pendingTransactionsChanged)) { notification in
                    if let count = notification.object as? Int {
                        pendingCount = count
                        UNUserNotificationCenter.current().setBadgeCount(count) { error in
                            if let error = error {
                                print("Error setting badge count: \(error)")
                            }
                        }
                    }
                }
             */
        }
    }
}

// MARK: AppShortcuts: AppShortcutsProvider
// Register the app's shortcuts
struct AppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        return [
            .init(
                intent: CheckTransactionsIntent(),
                phrases: ["Check for new transactions in \(.applicationName)"],
                shortTitle: "Check Transactions",
                systemImageName: "arrow.clockwise"
            ),
            .init(
                intent: SyncTransactionsIntent(),
                phrases: ["Sync transactions in \(.applicationName)"],
                shortTitle: "Sync",
                systemImageName: "arrow.triangle.2.circlepath"
            )
        ]
    }
}

// MARK: Setup: backfill TrnCategory.lm_* and clear relationship once
@MainActor
func runTrnCategorySetupOnce(context: ModelContext) {
    let defaults = UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync") ?? .standard
    let key = "setup_trncategory_lm_fields_v1"
    if defaults.bool(forKey: key) { return }
    do {
        let fetch = FetchDescriptor<TrnCategory>()
        let all = try context.fetch(fetch)
        var cleared = 0
        for trn in all {
            // Avoid dereferencing a potentially invalid LMCategory instance; just clear the link.
            if trn.lm_category != nil {
                trn.lm_category = nil
                cleared += 1
            }
        }
        if cleared > 0 {
            try context.save()
        }
        defaults.set(true, forKey: key)
        print("Setup complete: cleared \(cleared) TrnCategory relationships")
    } catch {
        print("Setup failed: \(error)")
    }
}

/*
 updated 7/8/25, added SettingsView
 */
import SwiftUI
import SwiftData
import FinanceKit
import BackgroundTasks
import os
import StoreKit
import InAppSupport

struct MainView: View {
    @Environment(\.modelContext) private var modelContext
    /// Owned by RootContainerView rather than created here, so the transactions
    /// pane and MainView share one instance — and so it survives the size-class
    /// change that rebuilds MainView when the device folds.
    @ObservedObject var wallet: Wallet
    
    @State private var apiConnected = false
    @State private var showingTokenPrompt = false
    @State private var showingAccountView = false
    @State private var isShowingAccountSelectionDialog = false
    @State private var apiToken = ""
    @State private var walletsConnected = 0
    /// FinanceKit access as of the last check; nil until the first one.
    @State private var walletAccess: WalletAccess?
    /// Synced accounts Wallet stopped sharing, as of the last sync.
    @State private var unsharedAccountNames: [String] = []
    @State private var pendingCount = 0
    @State private var errorCount = 0
    @State private var completedCount = 0
    @State private var uncategorizedCount = 0
    @State private var isSyncing = false
    @State private var syncError: String?
    
    @State private var user: User?
    //@State private var userName: String = "Loading..."
    //@State private var budgetName: String = ""
    
    private let keychain = Keychain()
    @State private var appleWallet: AppleWallet
    @State private var showingPreviewTransactions = false
    @State private var transactions: [Transaction] = []
    @State private var syncProgress: SyncBroker.SafeSyncProgress?
    @State private var showingSyncProgress = false
    

    @AppStorage("enableBackgroundJob", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var enableBackgroundJob = false
    @AppStorage("autoImportTransactions", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var autoImportTransactions = false
    @AppStorage("backgroundJobFrequency", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var backgroundJobFrequency: Int = 1
    @AppStorage("enableBackgroundDelivery", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var enableBackgroundDelivery = false
    /// Set once by BackgroundDeliveryMigration; the alert clears it on dismiss.
    @AppStorage(BackgroundDeliveryMigration.noticePendingKey, store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var backgroundDeliveryNoticePending = false
    @AppStorage("categorize_incoming", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var categorize_incoming = true
    @AppStorage("is_test_flight", store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var is_test_flight = false
    /// Set by SyncBroker when a run had to clear a category mapping LM would
    /// not accept. Stays set until the user has been to the category screen,
    /// so a later clean run can't retract the banner before it's been read.
    @AppStorage(SyncBroker.invalidCategoryMappingCountKey, store: UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync")) private var invalidCategoryMappingCount = 0
    
    
    @State private var showingJobSheet = false
    @State private var showingSettingsSheet = false
    @State private var showingCategorySheet = false
    @State private var showingHelpSheet = false

    @ObservedObject private var feedbackService = FeedbackService.shared

    @StateObject private var announcementStore = AnnouncementStore()
    @State private var showingAnnouncements = false

    private let appDelegate: AppDelegate

    @State private var refreshTrigger = UUID()

    @State private var isVerifyingToken = false

    @State private var isSimulator = false

    @State private var registrationMessage: PushRegistrationResponse?
    var logger: Logger!
    
    private var backgroundJobFrequencyText: String {
        switch backgroundJobFrequency {
        case 1: return "hour"
        case 2: return "6 hours"
        case 3: return "12 hours"
        case 4: return "24 hours"
        case 5: return "2 hours"
        case 6: return "3 hours"
        default: return "hour"
        }
    }

    /// False only in the two-pane layout, where `TransactionSectionsView` covers
    /// the same ground in the trailing pane. True everywhere else — folded, and
    /// unfolded in portrait. Passed explicitly rather than derived from
    /// `horizontalSizeClass`, because inside a ~433pt pane this subtree reports
    /// compact and would draw the wrong conclusion.
    private let showsTransactionsSection: Bool

    init(
        context: ModelContext,
        appDelegate: AppDelegate,
        wallet: Wallet,
        showsTransactionsSection: Bool = true
    ) {
        self.appDelegate = appDelegate
        self.showsTransactionsSection = showsTransactionsSection
        _wallet = ObservedObject(wrappedValue: wallet)

        let keychain = Keychain()
        var initialToken = ""
        do{
           initialToken = try keychain.retrieveTokenFromKeychain()
        } catch {
           initialToken = ""
        }

        if( Utility.isMockEnvironment() ){
            let appleWallet = MockAppleWallet()
            appleWallet.logHandler = { [weak wallet] message, level in
                Task { @MainActor in wallet?.addLog(message: message, level: level) }
            }
            _appleWallet = State(initialValue: appleWallet)
        }else{
            let appleWallet = AppleWallet()
            appleWallet.logHandler = { [weak wallet] message, level in
                Task { @MainActor in wallet?.addLog(message: message, level: level) }
            }
            _appleWallet = State(initialValue: appleWallet)
        }
        
        _apiToken = State(initialValue: initialToken)
        _transactions = State(initialValue: [])
        
        //print("MainView init with enable=\(enableBackgroundJob) and freq=\(backgroundJobFrequency)")
        
        #if targetEnvironment(simulator)
        _isSimulator = State(initialValue: true)
        #endif
        
        logger = Logger(subsystem: "com.littlebluebug.AppleCardSync", category: "MainView")
        
        
    }
    
    private let storage = Storage()
    
    // MARK: main view body
    var body: some View {
        NavigationStack() {
            VStack {
                List {
                    if invalidCategoryMappingCount > 0 {
                        invalidCategoryMappingSection()
                    }
                    lunchMoneyApiSection()
                    if(apiConnected) {
                        appleWalletSection()
                        if(walletsConnected>0){
                            if showsTransactionsSection {
                                transactionSyncSection()
                            }
                            optionButtons()
                            //automateButtons()
                        }
                    }
                }
                .refreshable {
                    //checkApiToken()
                    refreshView()
                    await refreshWalletAccess()
                    //refreshWalletTransactions()
                    await setIsTestFlight()
                    await refreshFeedback()
                }

            }
            .onAppear {
                refreshView()
                refreshTrigger = UUID()
            }
            .task {
                refreshView()
                await refreshWalletAccess()
                await refreshFeedback()
            }
            .navigationTitle("Lunch Sync")
            .toolbar {
                // The two badged items carry status, so they get a high
                // visibility priority: on iPhone Duo the toolbar becomes a
                // vertical bar and items overflow bottom-to-top, and the HIG
                // asks for badged items to stay visible longest.
                if #available(iOS 27.0, *) {
                    ToolbarItem(placement: .primaryAction) { helpToolbarButton() }
                        .visibilityPriority(.high)
                } else {
                    ToolbarItem(placement: .primaryAction) { helpToolbarButton() }
                }

                if(categorize_incoming){
                    if #available(iOS 27.0, *) {
                        ToolbarItem(placement: .primaryAction) { categoryToolbarButton() }
                            .visibilityPriority(.high)
                    } else {
                        ToolbarItem(placement: .primaryAction) { categoryToolbarButton() }
                    }
                }

                ToolbarItem(placement: .primaryAction) { settingsToolbarButton() }
            }
            .sheet(isPresented: $showingJobSheet) {
                backgroundSyncSheet()
            }
            .sheet(isPresented: $showingSettingsSheet) {
                SettingsView(isPresented: $showingSettingsSheet)
            }
            .sheet(isPresented: $showingCategorySheet) {
                NavigationStack {
                    CategoryView(context: modelContext, appDelegate: appDelegate)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") {
                                    showingCategorySheet = false
                                }
                            }
                        }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .onDisappear {
                    // The user has seen the mappings; drop the banner.
                    invalidCategoryMappingCount = 0
                    refreshTrigger = UUID()
                }
            }
            .sheet(isPresented: $showingHelpSheet) {
                NavigationStack {
                    FeedbackHomeView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") {
                                    showingHelpSheet = false
                                }
                            }
                        }
                }
                .presentationDetents([.large])
                .onDisappear {
                    FeedbackScreenSnapshot.shared.clear()
                    // Threads read inside the sheet clear their unread flag
                    // server-side; resync so the header dot matches.
                    Task { await refreshFeedback() }
                }
            }
        }.navigationTitle("Lunch Sync")
        .onAppear {
            checkApiToken()
            checkAnnouncements()
            // Cold launch from a tapped support-reply notification.
            openHelpFeedbackFromNotification()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshView()
            setBackgroundDelivery(enabled: enableBackgroundDelivery)
            checkAnnouncements()
            // Picks up the change when the user comes back from Settings.
            Task { await refreshWalletAccess() }
            // Support replies land while we're backgrounded; the header dot is
            // only as fresh as the last list_conversations call, and .task
            // above runs once per view lifetime. Re-poll on every foreground.
            Task { await refreshFeedback() }
        }
        .onChange(of: refreshTrigger) { _, _ in
            refreshView()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openHelpFeedback)) { _ in
            openHelpFeedbackFromNotification()
        }
        .onChange(of: feedbackService.unreadCount) { _, _ in
            // Threads opened or archived in the sheet change the count
            // without a refresh from here.
            storeFeedbackUnreadCount()
        }
        .alert("Background Delivery Is Now On", isPresented: $backgroundDeliveryNoticePending) {
            Button("OK", role: .cancel) {}
            Button("Background Settings") {
                showingJobSheet = true
            }
        } message: {
            Text("Lunch Sync now uses Apple's Background Delivery to sync new Wallet transactions, usually soon after they happen. Background Sync (push-based) has been turned off and will be removed in a future update.\n\nPlease use Background Delivery and let us know how it works. If you run into problems, you can turn Background Sync back on in Background Settings.")
        }
        .sheet(isPresented: $showingAnnouncements, onDismiss: {
            announcementStore.markUnseenAsRead()
        }) {
            AnnouncementsView(announcements: announcementStore.unseen) {
                showingAnnouncements = false
            }
        }
        .sheet(isPresented: $showingSyncProgress) {
            VStack(spacing: 20) {
                ProgressView()
                    .scaleEffect(1.5)
                    .padding()
                
                if let progress = syncProgress {
                    Text("\(progress.current) of \(progress.total) transactions")
                        .font(.headline)
                    
                    Text(progress.status)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                    
                    ProgressView(value: Double(progress.current), total: Double(progress.total))
                        .padding(.horizontal)
                }
                
                Button(role: .cancel) {
                    isSyncing = false
                    showingSyncProgress = false
                } label: {
                    Text("Cancel")
                        .foregroundColor(.red)
                }
                .padding()
            }
            .padding()
            .presentationDetents([.medium])
            .interactiveDismissDisabled()
        }

    }
    
    // MARK: setBackgroundDelivery
    private func setBackgroundDelivery(enabled: Bool){        
        if #available(iOS 26.0, *) {
            if enabled {
                FinanceStore.shared.enableBackgroundDelivery(for: [.transactions, .accounts, .accountBalances], frequency: .hourly)
                //wallet.addLog(message: "MV: BackgroundDelivery enabled", level: 2)
            }else{
                FinanceStore.shared.disableBackgroundDelivery(for: [.transactions, .accounts, .accountBalances])
                //wallet.addLog(message: "MV: BackgroundDelivery disabled", level: 1)
            }
        }else{
            //wallet.addLog(message: "MV: setBackgroundDelivery not available on this OS \(enabled)", level: 1)
        }
    }
    
    private func backgroundSyncSheet() -> some View {
        NavigationStack {
            List {
                
                Section {
                    
                    Toggle("Enable background sync", isOn: $enableBackgroundJob.animation())
                        .disabled(walletsConnected < 1)
                        .onChange(of: enableBackgroundJob) { _, newValue in
                            if !newValue {
                                if let token = appDelegate.notificationDelegate.currentDeviceToken {
                                    Task {
                                        let response = await PushAPI.registerForPushNotifications(deviceToken: token, active: false, frequency: backgroundJobFrequency)
                                        await MainActor.run {
                                            registrationMessage = response
                                        }
                                    }
                                } else {
                                    print("Device token not yet available (Enable background sync)")
                                    DispatchQueue.main.async {
                                        UIApplication.shared.registerForRemoteNotifications()
                                    }
                                }
                            } else {
                                if let token = appDelegate.notificationDelegate.currentDeviceToken {
                                    Task {
                                        let response = await PushAPI.registerForPushNotifications(deviceToken: token, active: true, frequency: backgroundJobFrequency)
                                        await MainActor.run {
                                            registrationMessage = response
                                        }
                                    }
                                }else{
                                    print("couldn't get token")
                                }
                            }
                            
                        }
                    
                    if enableBackgroundJob {
                        Picker("Check for transactions every", selection: $backgroundJobFrequency) {
                            Text("Hour").tag(1)
                            Text("2 hours").tag(5)
                            Text("3 hours").tag(6)
                            Text("6 hours").tag(2)
                            Text("12 hours").tag(3)
                            Text("24 hours").tag(4)
                        }
                        .onChange(of: backgroundJobFrequency) { _, newValue in
                            
                            if let token = appDelegate.notificationDelegate.currentDeviceToken {
                                Task {
                                    let response = await PushAPI.registerForPushNotifications(deviceToken: token, active: true, frequency: backgroundJobFrequency)
                                    await MainActor.run {
                                        registrationMessage = response
                                    }
                                }
                            } else {
                                print("Device token not yet available (enableBackgroundJob)")
                                DispatchQueue.main.async {
                                    UIApplication.shared.registerForRemoteNotifications()
                                }
                            }
                        }
                    }
                    
                    
                
                } footer: {
                    
                    VStack{
                        Text("Background Sync sends a push notification to trigger a sync, at a frequency you select. It will be removed in a future update; Background Delivery is recommended.")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let message = registrationMessage {
                            let fullToken = appDelegate.notificationDelegate.currentDeviceToken ?? "Not found"
                            let shortToken: String = String(fullToken.suffix(4))
                            #if DEBUG
                            let environment = "Test"
                            #else
                            let environment = "Production"
                            #endif

                            let postText = "Device *\(shortToken), env \(environment)"
                            Text(message.status ?
                                 "Registered successfully with frequency of ^[\(message.frequency ?? 1) hour](inflect:true). \(postText)" :
                                "Registered failed with \(message.message). \(postText)").frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if #available(iOS 26.0, *) {
                    Section{
                        Toggle("Enable background delivery", isOn:$enableBackgroundDelivery.animation())
                            .onChange(of:enableBackgroundDelivery){ _, newValue in
                                if !newValue {
                                    setBackgroundDelivery(enabled: false)
                                }else{
                                    setBackgroundDelivery(enabled: true)
                                }
                            }
                    } footer: {
                        Text("Background Delivery syncs when a transaction happens in real time, up to once per hour.")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                
                Section{
                    Toggle("Import Transactions Automatically", isOn: $autoImportTransactions)
                        .disabled(walletsConnected < 1)
                }footer: {
                    Text("Send transactions to LunchMoney after a sync. Leave off to import manually.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                
                
            }
            .navigationTitle("Background Sync")
            
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        showingJobSheet = false
                    }
                }
            }
        }
        .presentationDetents([.fraction(0.7), .large])
    }
    
    // MARK: checkAnnouncements
    private func checkAnnouncements() {
        announcementStore.checkForUnseen(freshInstall: apiToken.isEmpty)
        guard !announcementStore.unseen.isEmpty else { return }
        // Don't fight another sheet for the presentation slot
        if !showingJobSheet && !showingSettingsSheet && !showingCategorySheet
            && !showingSyncProgress && !showingPreviewTransactions
            && !backgroundDeliveryNoticePending {
            showingAnnouncements = true
        }
    }

    // MARK: invalidCategoryMappingSection
    /// Shown after a sync run cleared a mapping that pointed at a category
    /// group or a deleted category. Those transactions synced without a
    /// category rather than failing, but the mapping needs a new target
    /// before anything else lands in it.
    private func invalidCategoryMappingSection() -> some View {
        Section {
            Button {
                showingCategorySheet = true
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(invalidCategoryMappingCount) category mapping\(invalidCategoryMappingCount == 1 ? "" : "s") cleared")
                            .font(.headline)
                            .foregroundColor(.primary)
                        Text("Lunch Money won't accept a category group on a transaction. Those transactions synced without a category — tap to pick a new one.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: lunchMoneyApiSection
    private func lunchMoneyApiSection() -> some View {
        Section {
            NavigationLink {
                TokenPromptView(
                    isPresented: $showingTokenPrompt,
                    apiToken: $apiToken,
                    onSave: {
                        apiConnected = true
                    },
                    allowDismissal: true
                )
                .onDisappear {
                    handleTokenPromptDismiss()
                }
            } label: {
                HStack {
                    if isVerifyingToken {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: apiConnected ? "checkmark.icloud.fill" : "icloud.slash.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(apiConnected ? .green : .red)
                    }
                    VStack {
                        HStack {
                            if isVerifyingToken {
                                Text("Verifying Token...")
                            }else if(apiConnected){
                                VStack{
                                    HStack{
                                        Text("\(user?.userName ?? "Not authenticated")")
                                        Spacer()
                                    }
                                    HStack{
                                        Text("\(user?.budgetName ?? "")").font(.caption)
                                        Spacer()
                                    }
                                }
                                
                            } else {
                                Text("Not Connected")
                            }
                            Spacer()
                        }
                    }
                }
            }
            /*
            if isSimulator {
                NavigationLink {
                    APITestView()
                } label: {
                    HStack {
                        Image(systemName: "terminal.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.blue)
                        Text("API Test")
                        Spacer()
                    }
                }
            }
            */
        }
        /*header: {
            Text("Lunch Money Account")
        }*/
        /*footer: {
            if(apiConnected) {
                Text("Connected as \(userName)")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
         */
    }
    
    // MARK: appleWalletSection
    private func appleWalletSection() -> some View {
        Section("Wallet Accounts") {
            NavigationLink {
                AccountSelectionView(
                    isPresented: $isShowingAccountSelectionDialog,
                    onSave: {
                        refreshView()
                        refreshTrigger = UUID()
                    },
                    allowDismissal: true,
                    wallet: wallet
                )
                .onDisappear {
                    refreshTrigger = UUID()
                }
            } label: {
                HStack {
                    if walletAccess == .denied || !unsharedAccountNames.isEmpty {
                        // Accounts are still selected, but nothing can be read
                        // from them, so don't show the green check.
                        Image(systemName: "exclamationmark.triangle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.orange)
                    } else {
                        Image(systemName: walletsConnected>0 ? "checkmark.rectangle.fill" : "rectangle.on.rectangle.slash.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(walletsConnected>0 ? .green : .red)
                    }
                    VStack {
                        HStack {
                            if walletAccess == .denied {
                                Text("^[\(walletsConnected) Account](inflect:true) Not Syncing")
                            } else if !unsharedAccountNames.isEmpty {
                                Text("^[\(unsharedAccountNames.count) Account](inflect:true) Not Syncing")
                            } else if walletsConnected>0 {
                                Text("^[\(walletsConnected) Account](inflect:true) Connected")
                            } else {
                                Text("None Connected")
                            }
                            Spacer()
                        }
                    }
                }
            }

            if walletAccess == .denied {
                walletAccessDeniedRow()
            } else if !unsharedAccountNames.isEmpty {
                walletAccountsUnsharedRow()
            }
        }
    }

    /// Shown while Wallet access is on but some synced accounts are missing
    /// from what FinanceKit returns, e.g. after the user's account selection
    /// for Lunch Sync changed. Syncs keep "succeeding" with nothing in them.
    private func walletAccountsUnsharedRow() -> some View {
        let names = unsharedAccountNames.formatted(.list(type: .and))
        return VStack(alignment: .leading, spacing: 8) {
            Label("Wallet Isn't Sharing \(names)", systemImage: "wallet.bifold")
                .font(.headline)
                .foregroundStyle(.orange)
            Text("Wallet access is on, but iOS isn't giving Lunch Sync \(names), so nothing new from it will sync to Lunch Money. Turn it back on for Lunch Sync in Settings. If you moved to a new iPhone, select it again under Wallet Accounts. If you no longer use it, deselect it there.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("Open Settings")
            }
            // Bordered so only the button is tappable, not the whole row.
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(.vertical, 4)
    }

    /// Shown in the Wallet Accounts section while FinanceKit access is denied.
    /// The only way back is Settings: `requestAuthorization()` doesn't prompt
    /// again after a denial.
    private func walletAccessDeniedRow() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Wallet Access Is Off", systemImage: "wallet.bifold")
                .font(.headline)
                .foregroundStyle(.orange)
            Text("Lunch Sync can't read your Apple Card, Apple Cash, or Savings transactions, so nothing new will sync to Lunch Money. iOS won't ask again, so turn Wallet access back on for Lunch Sync in Settings.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("Open Settings")
            }
            // Bordered so only the button is tappable, not the whole row.
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
        .padding(.vertical, 4)
    }
    
    // MARK: toolbar buttons
    // Each of these uses a Label rather than a bare Image: the system needs a
    // title to render the item in the vertical bar's overflow menu, where a
    // symbol on its own has nothing to show.
    private func helpToolbarButton() -> some View {
        Button {
            // Snapshot before the sheet covers the screen, so the
            // composer can offer the screen the user was just on.
            FeedbackScreenSnapshot.shared.capture()
            showingHelpSheet = true
        } label: {
            Label {
                Text("Help & Feedback")
            } icon: {
                // The dot is an overlay *on the symbol* rather than a
                // sibling in a ZStack: as a sibling the toolbar's glass
                // pass draws the symbol back over it and the dot reads
                // as if it were behind the icon.
                Image(systemName: "questionmark.bubble")
                    .overlay(alignment: .topTrailing) {
                        if feedbackService.unreadCount > 0 {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 9, height: 9)
                                .offset(x: 4, y: -4)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .accessibilityLabel(
            feedbackService.unreadCount > 0
                ? "Help & Feedback, \(feedbackService.unreadCount) unread"
                : "Help & Feedback"
        )
    }

    private func categoryToolbarButton() -> some View {
        Button {
            showingCategorySheet = true
        } label: {
            Label("Wallet Categories", systemImage: "tag")
        }
        // The system toolbar badge, not a hand-drawn overlay on the symbol:
        // the overlay version never drew on iOS 27 (missing on device with an
        // unmapped MCC, and in the App Store screenshots whose demo data seeds
        // one). A count of 0 hides it.
        .badge(uncategorizedCount)
        .accessibilityLabel(
            uncategorizedCount > 0
                ? "Wallet Categories, \(uncategorizedCount) uncategorized"
                : "Wallet Categories"
        )
    }

    private func settingsToolbarButton() -> some View {
        Button {
            showingSettingsSheet = true
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
    }

    // MARK: transactionSyncSection
    // Shown whenever there's no trailing pane to hold it — folded, and unfolded
    // in portrait. In unfolded landscape `TransactionSectionsView` covers the
    // same ground in the pane, so this is suppressed to avoid duplicating it.
    private func transactionSyncSection() -> some View {
        Section{
            NavigationLink {
                TransactionListView(wallet: wallet, syncStatus: .pending)
                    .onDisappear {
                        refreshTrigger = UUID()
                    }
            } label: {
                HStack {
                    Image(systemName: "questionmark.app.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(pendingCount>0 ? .green : .gray)
                    VStack {
                        HStack {
                            Text("^[\(pendingCount) Transaction](inflect:true) Pending Sync")
                            Spacer()
                        }
                    }
                }
            }
            .disabled(pendingCount == 0)

            if(errorCount>0){
                NavigationLink {
                    TransactionListView(wallet: wallet, syncStatus: .never)
                        .onDisappear {
                            refreshTrigger = UUID()
                        }
                } label: {
                    HStack {
                        Image(systemName: "exclamationmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(errorCount>0 ? .red : .gray)
                        VStack {
                            HStack {
                                Text("^[\(errorCount) Transaction Sync Errors](inflect:true) ")
                                Spacer()
                            }
                        }
                    }
                }
                .disabled(errorCount == 0)
            }

            NavigationLink {
                TransactionListView(wallet: wallet, syncStatuses: [.complete, .skipped])
                    .onDisappear {
                        refreshTrigger = UUID()
                    }
            } label: {
                HStack {
                    Image(systemName: "checkmark.seal.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(completedCount>0 ? .green : .gray)
                    VStack {
                        HStack {
                            Text("^[\(completedCount) Transaction](inflect:true) Completed")
                            Spacer()
                        }
                    }
                }
            }
            .disabled(completedCount == 0)
        } header: {
            Text("Transactions")
        } footer: {
            ActivityLogLink(wallet: wallet)
        }
    }

    
    // MARK: optionButtons
    private func optionButtons() -> some View {
        Section{
            
            Button {
                refreshWalletTransactions()
            } label: {
                HStack {
                    Image(systemName: "wallet.bifold")
                    Text("Get Latest Wallet Transactions")
                    Spacer()
                }
            }
            .disabled(walletsConnected < 1)
            
            Button {
                Task {
                    wallet.addLog(message: "MV: importing \(pendingCount) transactions for \(walletsConnected) accounts", level: 1)
                    await importPendingTransactions()
                    updateBadgeCount()
                }
            } label: {
                HStack {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("Sync \(pendingCount) Transactions to Lunch Money")
                    Spacer()
                }
            }
            .disabled(pendingCount < 1)
            
            Button {
                showingJobSheet = true
            } label: {
                HStack {
                    Image(systemName: (enableBackgroundJob || enableBackgroundDelivery) ? "clock.badge.checkmark.fill" : "clock.badge.xmark.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle((enableBackgroundJob || enableBackgroundDelivery) ? .green : .gray)
                    Text("Background Sync")
                    Spacer()
                }
            }
        } header: {
            Text("Import Transactions")
        } footer: {
            if enableBackgroundJob {
                Text("A background task will check for new transactions every \(backgroundJobFrequencyText).").foregroundStyle(.secondary)
            }else if(enableBackgroundDelivery){
                Text("Background delivery is enabled.").foregroundStyle(.secondary)
            }else{
                Text("No background sync currently scheduled").foregroundStyle(.secondary)
            }
        }
    }
    
    // MARK: automateButtons
    private func automateButtons() -> some View {
        Section {
            Button {
                showingJobSheet = true
            } label: {
                HStack {
                    Image(systemName: enableBackgroundJob ? "clock.badge.checkmark.fill" : "clock.badge.xmark.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(enableBackgroundJob ? .green : .red)
                    VStack(alignment: .leading) {
                        Text("Background Sync Settings")

                        if enableBackgroundJob {
                            Text("Enabled - Every \(backgroundJobFrequency == 0 ? "15 minutes" : backgroundJobFrequency == 1 ? "hour" : "\(backgroundJobFrequency * 6) hours")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Disabled")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                }
            }
        
        } header: {
            Text("Background Import")
        }
    }
    
    // MARK: import buttons
    
    private func importButtons() -> some View {
        Section{
            
            Button {
                Task {
                    // Disable the button while loading
                    showingPreviewTransactions = false
                    let accounts = wallet.getSyncedAccounts()
                    transactions = try await appleWallet.fetchhWalletTransactionsForAccounts(accounts: accounts, logPrefix:"MV")
                    
                    // Show preview only after transactions are loaded
                    showingPreviewTransactions = true
                }
            } label: {
                HStack {
                    Text("Review transactions for import")
                    Spacer()
                    Image(systemName: "arrow.down.circle.fill")
                }
            }
            .disabled(walletsConnected < 1 || showingPreviewTransactions)
            .sheet(isPresented: $showingPreviewTransactions) {
                PreviewTransactionsView(
                    transactions: transactions,
                    onImport: { selectedTransactions in
                        wallet.stageHistoricalImport(selectedTransactions)
                        refreshView()
                    }
                )
            }
        } header: {
            Text("Import Historical Transactions")
        } footer: {
            Text("See a list of transactions by month from your Wallet to import into Lunch Money").foregroundStyle(.secondary)
        }
        
    }
    
    // MARK: refreshView
    private func refreshView(){
        //print("refreshView")
        // Only the pending count is still read here — it drives the sync button
        // and the progress total. The completed and error counts moved to
        // TransactionSectionsView with the section that displayed them, so
        // fetching them here would be two unbounded fetches for nothing.
        pendingCount = wallet.getTransactionsWithStatus(.pending).count
        errorCount = wallet.getTransactionsWithStatus(.never).count
        completedCount = wallet.getTransactionsWithStatus([.complete, .skipped]).count
        walletsConnected = wallet.getSyncedAccounts().count
        
        // Count uncategorized TrnCategory objects
        let fetchDescriptor = FetchDescriptor<TrnCategory>(
            predicate: #Predicate<TrnCategory> { $0.lm_id == "" }
        )
        uncategorizedCount = (try? modelContext.fetch(fetchDescriptor).count) ?? 0
        
        updateBadgeCount()
    }
    
    private func setIsTestFlight() async{
        
        var isTestFlight: Bool {
            get async {
                do {
                    let appTransaction = try await AppTransaction.shared
                    switch appTransaction {
                    case .verified(let transaction):
                        // TestFlight builds will have a sandbox environment
                        return transaction.environment == .sandbox
                    case .unverified:
                        return false
                    }
                } catch {
                    return false
                }
            }
        }
        is_test_flight = await isTestFlight
    }
    
    // MARK: importPendingTransactions
    private func importPendingTransactions() async {
        guard !isSyncing else { return }

        await MainActor.run {
            isSyncing = true
            syncError = nil
            showingSyncProgress = true
            syncProgress = SyncBroker.SafeSyncProgress(current: 0, total: pendingCount, status: "Starting sync...")
        }
        
        do {
            let syncBroker = SyncBroker(context: modelContext, logPrefix: "MV")
            try await withBackgroundAssertion("importPendingTransactions") {
                try await syncBroker.syncTransactions(prefix: "MV", shouldContinue: {
                    isSyncing
                }) { progress in
                    syncProgress = progress
                }
            }
            await MainActor.run {
                refreshView()
                updateBadgeCount()
                isSyncing = false
                showingSyncProgress = false
            }
        } catch {
            await MainActor.run {
                syncError = "Failed to sync: \(error.localizedDescription)"
                isSyncing = false
                showingSyncProgress = false
            }
        }
    }
    
    // MARK: refreshWalletTransactions
    private func refreshWalletTransactions() {
        let syncBroker = SyncBroker(context: modelContext)
        Task {
            do {
                try await withBackgroundAssertion("refreshWalletTransactions") {
                    let preFetchedWalletData = try await appleWallet.getPreFetchedWalletData(logPrefix: "MV")
                    _ = try await syncBroker.fetchTransactions(
                        prefix: "MV",
                        showAlert: true,
                        skipSync: true,
                        progress: { progressMessage in
                            //print("refreshWalletTransactions Progress: \(progressMessage)")
                        },
                        preFetchedWalletData: preFetchedWalletData
                    )
                }
                //print("refreshWalletTransactions Completed with \(pendingCount) pending transactions")
                refreshView()
            } catch {
                print("Error: \(error)")
            }
            await refreshWalletAccess()
        }
    }

    // MARK: refreshWalletAccess
    private func refreshWalletAccess() async {
        let access = await appleWallet.accessStatus()
        // Written by whichever sync ran last, the background extension included.
        let unshared = WalletFetchStatus.unsharedAccountNames
        await MainActor.run {
            walletAccess = access
            unsharedAccountNames = unshared
        }
    }

    // MARK: utility functions
    /// Pulls the feedback list and mirrors its unread count into the app
    /// icon badge. Use this rather than calling `feedbackService.refresh()`
    /// directly so the icon can't drift from the help button's dot.
    private func refreshFeedback() async {
        await feedbackService.refresh()
        storeFeedbackUnreadCount()
    }

    /// Caches the unread count in the app group, where SyncBroker (also run by
    /// the background extension, which never talks to the feedback server)
    /// reads it when it sets the badge, then re-applies the badge. Skipped
    /// after a failed refresh: the service's count is still 0 if nothing has
    /// loaded yet, and that must not wipe a reply cached by an earlier launch.
    private func storeFeedbackUnreadCount() {
        guard feedbackService.hasLoadedOnce, feedbackService.lastError == nil else { return }
        let defaults = UserDefaults(suiteName: LMAPIVersion.appGroupSuiteName) ?? .standard
        let unread = feedbackService.unreadCount
        guard defaults.integer(forKey: SyncBroker.feedbackUnreadCountKey) != unread else { return }
        defaults.set(unread, forKey: SyncBroker.feedbackUnreadCountKey)
        updateBadgeCount()
    }

    /// Opens Help & Feedback if a support-reply notification was tapped.
    /// Driven by a flag as well as the notification so a tap that launched the
    /// app (before this view existed) still lands here.
    private func openHelpFeedbackFromNotification() {
        guard NotificationDelegate.pendingOpenHelpFeedback else { return }
        NotificationDelegate.pendingOpenHelpFeedback = false
        showingHelpSheet = true
        Task { await refreshFeedback() }
    }

    private func updateBadgeCount() {
        let finalPendingCount = wallet.getTransactionsWithStatus(.pending).count
        let fetchDescriptor = FetchDescriptor<TrnCategory>(
            predicate: #Predicate<TrnCategory> { $0.lm_id == "" }
        )
        let uncategorizedCount = (try? modelContext.fetch(fetchDescriptor).count) ?? 0
        let count = finalPendingCount
            + (categorize_incoming ? uncategorizedCount : 0)
            + SyncBroker.feedbackUnreadCount
        //print("MainView: Setting badge count to \(count)")
        UNUserNotificationCenter.current().setBadgeCount(count) { error in
            if let error = error {
                print("Error setting badge count: \(error)")
            }
        }
    }
        
    private func checkForStoredToken() {
        //print("checkForStoredToken")
        if let storedToken = try? keychain.retrieveTokenFromKeychain() {
            apiToken = storedToken
        }
    }
    
    private func checkApiToken() {
        if apiConnected {
            return
        }
        Task {
            await MainActor.run {
                isVerifyingToken = true
            }
            do {
                user = try await wallet.getAPIAccount()
                await MainActor.run {
                    apiConnected = true
                    isVerifyingToken = false
                }
            } catch {
                await MainActor.run {
                    //userName = "Not Authenticated"
                    isVerifyingToken = false
                }
            }
        }
    }
    
    private func handleTokenPromptDismiss() {
        // Re-verify token and refresh counts when returning from TokenPromptView
        let keychain = Keychain()
        var initialToken = ""
        do{
           initialToken = try keychain.retrieveTokenFromKeychain()
        } catch {
           initialToken = ""
        }        
        wallet.updateAPIToken(initialToken)
        apiConnected = false
        user = nil
        checkApiToken()
        refreshView()
        // Nudge any dependent views to refresh
        refreshTrigger = UUID()
    }
    
    
}

// Background assertions moved to Utility/BackgroundAssertion.swift so the
// silent-push path in LMPlaygroundApp can share them.

// MARK: preview
#Preview {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let schema = Schema([
        Transaction.self,
        Account.self,
        Log.self,
        Item.self,
        LMCategory.self,
        TrnCategory.self,
        TransactionHistory.self
    ])
    let container = try! ModelContainer(for: schema, configurations: config)
    let context = container.mainContext
    
    MainView(
        context: context,
        appDelegate: AppDelegate(),
        wallet: MockWallet(context: context, apiToken: "mock-token")
    )
    .modelContainer(container)
}


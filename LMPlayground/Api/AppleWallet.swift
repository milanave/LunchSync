import Foundation
import FinanceKit
import FinanceKitUI

struct MCCCode: Codable {
    let id: Int
    let mcc: String
    let description: String
}

struct PreFetchedWalletData {
    let transactions: [Transaction]
    let accounts: [Account]
}

/// What the app can currently do with FinanceKit. `requestAuth()` used to fold
/// "data unavailable" and "the status call threw" into `.denied`, which made a
/// real denial impossible to tell apart from a transient condition, so each
/// gets its own case here.
enum WalletAccess: String {
    case authorized
    case notDetermined
    /// The user turned Wallet access off. `requestAuthorization()` won't prompt
    /// again in this state; only Settings can turn it back on.
    case denied
    /// `FinanceStore.isDataAvailable` is false: the device is locked and data
    /// protection is up, or FinanceKit isn't supported here. Usually transient.
    case dataUnavailable
    /// The authorization call itself threw.
    case error
}

/// Thrown by the fetch paths when FinanceKit access isn't `.authorized`, so
/// callers can tell a denial apart from an ordinary query failure.
struct WalletAccessError: LocalizedError, CustomStringConvertible {
    let access: WalletAccess
    var detail: String? = nil

    var errorDescription: String? {
        switch access {
        case .denied:
            return "FinanceKit not authorized (denied): Wallet access for Lunch Sync is turned off in Settings"
        case .notDetermined:
            return "FinanceKit not authorized (notDetermined): Wallet access hasn't been granted yet"
        case .dataUnavailable:
            return "FinanceKit data not available, skipping fetch"
        case .error:
            return "FinanceKit authorization check failed: \(detail ?? "unknown error")"
        case .authorized:
            return "FinanceKit authorized"
        }
    }

    // Callers log `\(error)`; make that read like the message, not the struct.
    var description: String { errorDescription ?? access.rawValue }
}

/// Outcome of the most recent FinanceKit transaction fetch, kept in the shared
/// app-group defaults so the app can show it after the background extension ran.
/// "Last updated" reads this rather than the newest log line, which was also
/// written by failed runs.
enum WalletFetchStatus {
    private static let successKey = "walletLastFetchSuccess"
    private static let failureKey = "walletLastFetchFailure"
    private static let failureReasonKey = "walletLastFetchFailureReason"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync") ?? .standard
    }

    static var lastSuccess: Date? { defaults.object(forKey: successKey) as? Date }
    static var lastFailure: Date? { defaults.object(forKey: failureKey) as? Date }
    static var lastFailureReason: String? { defaults.string(forKey: failureReasonKey) }

    /// The newest attempt failed: there is a failure and no success after it.
    static var lastAttemptFailed: Bool {
        guard let failure = lastFailure else { return false }
        guard let success = lastSuccess else { return true }
        return failure > success
    }

    static func recordSuccess(at date: Date = Date()) {
        defaults.set(date, forKey: successKey)
    }

    static func recordFailure(_ reason: String, at date: Date = Date()) {
        defaults.set(date, forKey: failureKey)
        defaults.set(reason, forKey: failureReasonKey)
    }

    private static let unsharedKey = "walletUnsharedAccountNames"

    /// Synced accounts FinanceKit stopped returning even though access is
    /// authorized. Empty when every synced account is visible.
    static var unsharedAccountNames: [String] { defaults.stringArray(forKey: unsharedKey) ?? [] }

    /// Records the result of `AppleWallet.unsharedAccounts(of:)`. A non-empty
    /// list also counts as a failure, recorded after the fetch's own success,
    /// so "Last updated" warns instead of reading as a normal sync.
    static func recordUnshared(_ names: [String]) {
        defaults.set(names, forKey: unsharedKey)
        if !names.isEmpty {
            recordFailure("Wallet isn't sharing \(names.joined(separator: ", ")) with Lunch Sync")
        }
    }
}

/// An account FinanceKit currently returns, as `AppleWallet.unsharedAccounts(of:)`
/// sees it. Enough to recognise a synced account whose ID changed.
struct VisibleWalletAccount {
    let id: String
    let name: String
    let type: String
}

class AppleWallet{
 
    /// Optional sink so callers that own a ModelContext (SyncBroker, the background
    /// handler) can mirror diagnostics into the shareable in-app log.
    var logHandler: ((String, Int) -> Void)?

    private func log(_ message: String, level: Int = 2) {
        print(message)
        logHandler?(message, level)
    }

    var authStatus: AuthorizationStatus = .notDetermined
    private var mccCodes: [MCCCode] = []
    var isSimulator: Bool = {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
        }()
    
    // Check if we're running in a background extension
    var isBackgroundExtension: Bool = {
        let isExtension = Bundle.main.bundleIdentifier?.contains("BackgroundHandler") == true
        //print("AppleWallet: isBackgroundExtension = \(isExtension), bundleIdentifier = \(Bundle.main.bundleIdentifier ?? "nil")")
        return isExtension
    }()
    
    // MARK: - MCC Code Loading and Lookup
    
    private func loadMCCCodes() {
        guard mccCodes.isEmpty else { return } // Only load once
        
        guard let url = Bundle.main.url(forResource: "MCC_Codes", withExtension: "json") else {
            print("Could not find MCC_Codes.json file")
            return
        }
        
        do {
            let data = try Data(contentsOf: url)
            mccCodes = try JSONDecoder().decode([MCCCode].self, from: data)
            print("Loaded \(mccCodes.count) MCC codes")
        } catch {
            print("Error loading MCC codes: \(error)")
        }
    }
    
    public func getMCCDescription(for mccCode: String) -> String? {
        loadMCCCodes() // Ensure codes are loaded
        return mccCodes.first { $0.mcc == mccCode }?.description
    }
    
    func getSimulatedAccounts() -> [Account] {
        return [
                Account(
                    id: "111111111",
                    name: "Apple Card",
                    balance: 1000.00,
                    lm_id: "",
                    lm_name: "",
                    available: 10000.00,
                    currency: "USD",
                    institution_name: "Bank of America",
                    institution_id: "BOFA1234",
                    lastUpdated: Date(),
                    sync: false
                ),
                Account(
                    id: "222222222",
                    name: "Visa Card",
                    balance: 2000.00,
                    lm_id: "",
                    lm_name: "",
                    available: 120000.00,
                    currency: "USD",
                    institution_name: "Chase Bank",
                    institution_id: "CHS1234",
                    lastUpdated: Date(),
                    sync: false
                ),
                Account(
                    id: "333333333",
                    name: "Apple Cash",
                    balance: 3000.00,
                    lm_id: "",
                    lm_name: "",
                    available: 130000.00,
                    currency: "USD",
                    institution_name: "Apple Cash",
                    institution_id: "ACSH1234",
                    lastUpdated: Date(),
                    sync: false
                )
            ]
            
        /*return [
            Account(id: "123456789", name: "Apple Card", balance: 1000, lm_id: ""),
            //Account(id: "5678", name: "Savings Account", balance: 2000, lm_id: ""),
            //Account(id: "9101", name: "Credit Account", balance: 3000, lm_id: "")
        ]*/
    }
    
    /// "Credit", "Savings" or "Cash", as stored in `Account.accountType`.
    static func accountType(of acct: FinanceKit.Account) -> String {
        if acct.liabilityAccount != nil {
            return "Credit"
        } else if acct.assetAccount?.accountDescription?.lowercased().contains("saving") == true {
            return "Savings"
        } else {
            return "Cash"
        }
    }

    /// Every account FinanceKit returns, with its latest balance.
    ///
    /// An account with no balance record at all is still returned, with
    /// balance 0 and `balanceUnavailable` set, so it can be listed and paired;
    /// `syncAccountBalances` leaves its stored and Lunch Money balances alone.
    /// It used to be dropped silently, which looked exactly like the account
    /// not being shared with the app (feedback c41a08ed, Apple Savings).
    func getWalletAccounts() async throws -> [Account] {
        print("getWalletAccounts starting")
        var accounts: [Account] = []
        let walletAccounts: [FinanceKit.Account] = try await fetchAccounts()

        // Shows whether FinanceKit returned an account at all, which tells a
        // missing balance apart from an account the user didn't share.
        let listing = walletAccounts
            .map { "\($0.displayName) (\(Self.accountType(of: $0)), \($0.id.uuidString.prefix(8)))" }
            .joined(separator: ", ")
        log("FinanceKit returned \(walletAccounts.count) account\(walletAccounts.count == 1 ? "" : "s")\(listing.isEmpty ? "" : ": \(listing)")", level: 2)

        let balanceLookup = BalanceLookup(wallet: self)
        for acct in walletAccounts {
            let accountType = Self.accountType(of: acct)
            print("getWalletAccounts \(acct.displayName) \(acct.id) type=\(accountType)")

            let accountLabel = "\(acct.displayName) (type=\(accountType), id \(acct.id.uuidString.prefix(8)))"
            var found: (balance: AccountBalance, source: String)?
            do {
                found = try await balanceLookup.latest(for: acct.id)
                if found == nil {
                    log("Wallet account \(accountLabel) has no balance in FinanceKit, neither booked in the last 7 days nor anywhere in its history; listing it without a balance, and its Lunch Money balance won't be updated", level: 1)
                }
            } catch {
                log("Wallet account \(accountLabel): balance lookup failed (\(error.localizedDescription)); listing it without a balance, and its Lunch Money balance won't be updated", level: 1)
            }

            guard let found else {
                let newAccount = Account(
                    id: acct.id.uuidString,
                    name: acct.displayName,
                    balance: 0.0,
                    lm_id: "",
                    lm_name: "",
                    available: 0.0,
                    currency: "USD",
                    institution_name: acct.institutionName,
                    institution_id: acct.id.uuidString,
                    lastUpdated: Date(),
                    sync: false,
                    accountType: accountType
                )
                newAccount.balanceUnavailable = true
                accounts.append(newAccount)
                continue
            }
            let (balance, source) = found

            var balanceAmount: Decimal = 0
            var accountBalanceDate: Date?
            var balanceDetail = ""

            switch balance.currentBalance {
            case .availableAndBooked(let available, let booked):
                // On a liability account `booked` is the amount owed and `available`
                // is available credit — pushing the latter to Lunch Money reports the
                // headroom as the balance. Decide from the account type, not from
                // creditDebitIndicator: that is a *sign* field ("increases a liability
                // or decreases an asset"), not an account-type field, and FinanceKit
                // has been observed reporting it inverted on balance data
                // (Apple DevForums 821902). One user's card flipped it mid-day on
                // 2026-08-14 and their LM balance jumped from 747.17 to 14,252.83 —
                // the two summing to their 15,000 credit limit.
                if acct.liabilityAccount != nil {
                    balanceAmount = booked.amount.amount
                } else {
                    balanceAmount = (available.creditDebitIndicator == FinanceKit.CreditDebitIndicator.credit) ?
                        booked.amount.amount : available.amount.amount
                }
                accountBalanceDate = booked.asOfDate
                balanceDetail = "case=availableAndBooked available=\(available.amount.amount) \(available.amount.currencyCode)(\(available.creditDebitIndicator)) booked=\(booked.amount.amount) \(booked.amount.currencyCode)(\(booked.creditDebitIndicator))"
            case .available(let available):
                balanceAmount = available.amount.amount
                accountBalanceDate = available.asOfDate
                balanceDetail = "case=available available=\(available.amount.amount) \(available.amount.currencyCode)(\(available.creditDebitIndicator))"
            case .booked(let booked):
                balanceAmount = booked.amount.amount
                accountBalanceDate = booked.asOfDate
                balanceDetail = "case=booked booked=\(booked.amount.amount) \(booked.amount.currencyCode)(\(booked.creditDebitIndicator))"
            @unknown default:
                balanceDetail = "case=unknown"
            }

            log("balance \(acct.displayName) type=\(accountType) \(balanceDetail) chosen=\(balanceAmount) source=\(source)\(accountBalanceDate.map { " asOf=\($0.formatted(.iso8601.year().month().day()))" } ?? "")", level: 2)

            let newAccount = Account(
                id: acct.id.uuidString,
                name: acct.displayName,
                balance: (balanceAmount as NSDecimalNumber?)?.doubleValue ?? 0.0,
                lm_id: "",
                lm_name: "",
                available: 0.0,
                currency: "USD",
                institution_name: acct.institutionName,
                institution_id: acct.id.uuidString,
                lastUpdated: accountBalanceDate ?? Date(),
                sync: false,
                accountType: accountType
            )
            accounts.append(newAccount)
        }
        print("getWalletAccounts returning \(accounts.count) accounts")
        return accounts
    }
    
    func getTransactions(accountIds: Set<String>) -> [Transaction]{
        return [
            Transaction( id: "1", account: "Checking", payee: "Grocery Store", amount: 50.00, date: Date(), lm_id: "", lm_account: "", sync: .pending),
            Transaction( id: "2", account: "Savings", payee: "Online Shop", amount: 150.75, date: Date(), lm_id: "", lm_account: "", sync: .pending),
            Transaction( id: "3", account: "Credit Card", payee: "Cafe", amount: 20.00, date: Date(), lm_id: "", lm_account: "", sync: .pending)
        ]
    }
    
    func getRandomTransaction() -> Transaction {
        // Account options with corresponding IDs
        let accountOptions = [
            ("Checking", "1234"),
            ("Savings", "5678"),
            ("Credit Card", "9101")
        ]
        
        // Random account selection
        let randomAccountTuple = accountOptions.randomElement()!
        
        // Payee options
        let payeeOptions = ["Groceries", "Movie tickets", "Coffee", "Gas"]
        
        // Generate random components
        let randomId = String(format: "%04d", Int.random(in: 1...9999))
        let amount = (Double.random(in: 10...500) * 100).rounded() / 100  // Rounds to 2 decimal places
        
        // Random date in past 3 days
        //let threeDaysAgo = Calendar.current.date(byAdding: .day, value: -3, to: Date())!
        let randomTimeInterval = TimeInterval.random(in: 0...259200) // 3 days in seconds
        let randomDate = Date(timeInterval: -randomTimeInterval, since: Date())
        
        return Transaction(
            id: randomId,
            account: randomAccountTuple.0,
            payee: payeeOptions.randomElement()!,
            amount: amount,
            date: randomDate,
            lm_id: "",
            lm_account: "",
            notes: "",
            category: "",
            type: "",
            accountID: randomAccountTuple.1,
            status: "",
            sync: .pending
        )
    }
    
    private func dataAvailable() -> Bool{
        var dataAvail: Bool = false
        dataAvail = FinanceStore.isDataAvailable(.financialData)
        print("FinanceKit data available check: \(dataAvail), isBackgroundExtension: \(isBackgroundExtension)")
        return dataAvail
    }
    
    /// Current FinanceKit access without prompting. Safe to call from the
    /// background extension and on every foreground.
    func accessStatus() async -> WalletAccess {
        await resolveAccess(prompting: false)
    }

    /// Like `accessStatus()`, but prompts while the status is `.notDetermined`.
    /// Once the user has denied access this returns `.denied` without showing
    /// anything, so a denial has to be fixed in Settings.
    func requestAccess() async -> WalletAccess {
        await resolveAccess(prompting: true)
    }

    private func resolveAccess(prompting: Bool) async -> WalletAccess {
        if isSimulator {
            return .authorized
        }

        // FinanceKit traps rather than throws when its store can't be opened,
        // so check availability before asking it anything else.
        guard dataAvailable() else {
            print("FinanceKit data not available")
            return .dataUnavailable
        }

        do {
            let status = prompting
                ? try await FinanceStore.shared.requestAuthorization()
                : try await FinanceStore.shared.authorizationStatus()
            print("FinanceKit authorization status: \(status)")
            switch status {
            case .authorized: return .authorized
            case .denied: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .error
            }
        } catch {
            print("FinanceKit authorization request error: \(error.localizedDescription)")
            return .error
        }
    }

    /// Throws `WalletAccessError` unless access is `.authorized`. Records the
    /// failure for "Last updated", except for `.dataUnavailable`: that's the
    /// normal state for a delivery that arrives while the phone is locked, and
    /// the next delivery after unlock picks the data up.
    private func requireAccess(_ access: WalletAccess) throws {
        guard access != .authorized else { return }
        let error = WalletAccessError(access: access)
        if access != .dataUnavailable {
            WalletFetchStatus.recordFailure(error.description)
        }
        throw error
    }
    
    func fetchAccounts() async throws -> [FinanceKit.Account] {
        let store = FinanceStore.shared
        let sortDescriptor = SortDescriptor(\FinanceKit.Account.displayName)
        //let predicate = #Predicate<FinanceKit.Account>{account in
        //    account.institutionName == "Apple" //.contains("Apple")
        //}
        let query = AccountQuery(sortDescriptors: [sortDescriptor], predicate: nil)
        let accounts : [FinanceKit.Account] = try await store.accounts(query: query)
        return accounts;
        /*
        for account in accounts {
            //print("Acc: \(account.displayName), \(String(describing: account.openingDate))")
            print(account)
            await fetchBalances(account:account)
        }*/
    }

    /// The synced accounts FinanceKit no longer returns, or nil when that
    /// can't be told (simulator, access not authorized, query failed).
    ///
    /// Access can stay `.authorized` while the user's account selection for
    /// the app no longer includes an account. FinanceKit then returns nothing
    /// for it and every sync quietly finds zero transactions; one user went
    /// six weeks without a sync after updating to iOS 27 (feedback e5555b31).
    /// Compares against `fetchAccounts()` rather than `getWalletAccounts()`,
    /// which also runs balance queries this check doesn't need.
    func unsharedAccounts(of synced: [Account]) async -> (missing: [Account], visible: [VisibleWalletAccount])? {
        guard !isSimulator, !synced.isEmpty else { return nil }
        guard await accessStatus() == .authorized else { return nil }
        do {
            let visible = try await fetchAccounts().map {
                VisibleWalletAccount(id: $0.id.uuidString, name: $0.displayName, type: Self.accountType(of: $0))
            }
            let visibleIDs = Set(visible.map(\.id))
            return (synced.filter { !visibleIDs.contains($0.id) }, visible)
        } catch {
            print("unsharedAccounts: fetchAccounts failed: \(error.localizedDescription)")
            return nil
        }
    }
    
    /// Lightweight result returned by `fetchWalletMetadata` — just the bits
    /// `SyncBroker.syncMetadata` needs to backfill `walletMetadataJSON`.
    struct WalletMetadataLookup {
        let financeKitId: String   // UUID string
        let metadataJSON: String?
    }

    /// Date-bounded metadata fetch for a single account. Mirrors the safe
    /// pattern from `refreshWalletTransactionsForAccounts`: query FinanceKit
    /// with only a date predicate (which it handles efficiently), and filter
    /// to the requested account in Swift afterwards. Avoids the buggy
    /// dynamic-`contains`-in-predicate path that hangs/crashes on large
    /// wallets.
    func fetchWalletMetadata(
        account: Account,
        startDate: Date,
        endDate: Date,
        logPrefix: String = ""
    ) async throws -> [WalletMetadataLookup] {
        guard let accountUUID = UUID(uuidString: account.id) else {
            print("\(logPrefix) fetchWalletMetadata: account.id is not a UUID: \(account.id)")
            return []
        }

        let sortDescriptor = SortDescriptor(\FinanceKit.Transaction.transactionDate, order: .reverse)
        let query = TransactionQuery(
            sortDescriptors: [sortDescriptor],
            predicate: #Predicate<FinanceKit.Transaction> { transaction in
                transaction.transactionDate >= startDate &&
                transaction.transactionDate <= endDate
            }
        )

        print("\(logPrefix) fetchWalletMetadata querying FinanceStore \(startDate) → \(endDate) for account \(account.name)")
        let transactions = try await FinanceStore.shared.transactions(query: query)
        let filtered = transactions.filter { $0.accountID == accountUUID }
        print("\(logPrefix) fetchWalletMetadata: \(transactions.count) raw, \(filtered.count) for this account")

        return filtered.map { txn in
            let mccString = txn.merchantCategoryCode.map { String(describing: $0) }
            let mccDesc = mccString.flatMap { getMCCDescription(for: $0) }
            let metadata = WalletMetadata(
                from: txn,
                accountDisplayName: account.name,
                institutionName: account.institution_name,
                merchantCategoryDescription: mccDesc
            )
            return WalletMetadataLookup(
                financeKitId: txn.id.uuidString,
                metadataJSON: metadata.toJSONString()
            )
        }
    }

    /*
     this fetches ALL transactions from the Wallet. Could be a lot.
     this is only used for importing transactions?
     */
    func fetchhWalletTransactionsForAccounts(accounts:[Account], logPrefix:String = "") async throws -> [Transaction]{
        var transactionsFound: [Transaction] = []
        let sortDescriptor = SortDescriptor(\FinanceKit.Transaction.transactionDate, order: .reverse)
        
        
        let accountUUIDs = accounts.compactMap { UUID(uuidString: $0.id) }
        let query = TransactionQuery(sortDescriptors: [sortDescriptor], predicate: #Predicate<FinanceKit.Transaction>{transaction in
            accountUUIDs.contains(transaction.accountID)
        })
        
        // this fetches all transactions.. 
        //let query = TransactionQuery(sortDescriptors: [sortDescriptor], predicate: nil)

        let transactions = try await FinanceStore.shared.transactions(query: query)
        //print("Fetched \(transactions.count) transactions from \(accounts.count) accounts:")
        
        for transaction in transactions {
            //print(transaction)
            
            // Find matching account name from accounts array
            let account = accounts.first(where: { $0.id == transaction.accountID.uuidString })
            let accountName = account?.name ?? ""
            let syncBalanceOnly = account?.syncBalanceOnly ?? false
            
            var amount = (transaction.transactionAmount.amount as NSDecimalNumber).doubleValue
            if transaction.creditDebitIndicator == .credit {
                amount = amount * -1
            }
            
            //print("fetchhWalletTransactionsForAccounts \(payeeDescription) \(transaction.status)=\(isPending)")
            
            let category_id = transaction.merchantCategoryCode.map { String(describing: $0) }
            let category_name = category_id.flatMap { getMCCDescription(for: $0) }

            let metadataJSON = WalletMetadata(
                from: transaction,
                accountDisplayName: account?.name,
                institutionName: account?.institution_name,
                merchantCategoryDescription: category_name
            ).toJSONString()

            let t = Transaction(
                id: transaction.id.uuidString,
                account: accountName,
                payee: transaction.transactionDescription,
                amount: amount,
                date: transaction.transactionDate,
                lm_id: "",
                lm_account: "",
                notes: transaction.status == .booked ? "booked" : "pending",
                category: "",
                type: String(describing: transaction.transactionType),
                accountID: transaction.accountID.uuidString,
                status: "",
                isPending: transaction.status == .booked ? false : true,
                sync: syncBalanceOnly ? .skipped : .pending,
                lm_category_id: "",
                lm_category_name: "",
                category_id: category_id,
                category_name: category_name,
                walletMetadataJSON: metadataJSON
            )
            t.addHistory(note: syncBalanceOnly ? "Created from fetch, skipping sync" : "Created from fetch", source:logPrefix)
            transactionsFound.append(t)
        }

        return transactionsFound
    }
    
    func getPreFetchedWalletData(logPrefix: String = "") async throws -> PreFetchedWalletData{
        do{
            let transactions = try await self.getRecentTransactions(logPrefix: logPrefix)
            let accounts = try await self.getWalletAccounts()
            let pfwd: PreFetchedWalletData = .init(
                transactions: transactions,
                accounts: accounts
            )
            return pfwd
        } catch let error as WalletAccessError {
            // Pass through unwrapped so callers can tell a denial apart.
            throw error
        } catch {
            print("getRecentTransactions failed to fetch transactions from FinanceStore: \(error.localizedDescription)")
            throw NSError(domain: "AppleWallet", code: -2, userInfo: [NSLocalizedDescriptionKey: "getRecentTransactions failed to fetch transactions from FinanceStore: \(error.localizedDescription)"])
        }
    }
    
    // this is a "safe" version meant to be the first thing that is called in the background extension
    // it attempts to only fetch the FinanceKit data
    func getRecentTransactions(logPrefix: String="") async throws -> [Transaction] {
        print("getRecentTransactions starting")
        
        // pick a date one month in the past
        let calendar = Calendar.current
        let endDate = Date()
        let startDate = calendar.date(byAdding: .day, value: -7, to: endDate)!
        let sortDescriptor = SortDescriptor(\FinanceKit.Transaction.transactionDate, order: .reverse)
        let query = TransactionQuery(
            sortDescriptors: [sortDescriptor],
            predicate: #Predicate<FinanceKit.Transaction> { transaction in
                transaction.transactionDate >= startDate &&
                transaction.transactionDate <= endDate
            }
        )
        
        // FinanceKit traps (rather than throws) if its internal store can't be
        // opened, e.g. shortly after unlock while data protection is still up,
        // so bail out before querying instead of crashing.
        // Non-prompting: this runs in the background extension.
        try requireAccess(await accessStatus())

        print("Executing FinanceStore query for date range \(startDate) to \(endDate)")
        var transactions: [FinanceKit.Transaction]
        do {
            transactions = try await FinanceStore.shared.transactions(query: query)
            print("getRecentTransactions got \(transactions.count) transactions")
            WalletFetchStatus.recordSuccess()
        } catch {
            print("getRecentTransactions failed to fetch transactions from FinanceStore: \(error.localizedDescription)")
            WalletFetchStatus.recordFailure(error.localizedDescription)
            throw NSError(domain: "AppleWallet", code: -2, userInfo: [NSLocalizedDescriptionKey: "getRecentTransactions failed to fetch transactions from FinanceStore: \(error.localizedDescription)"])
        }

        var transactionsFound: [Transaction] = []
        
        for transaction in transactions {
            var amount = (transaction.transactionAmount.amount as NSDecimalNumber).doubleValue
            if transaction.creditDebitIndicator == .credit {
                amount = amount * -1
            }
            
            let category_id = transaction.merchantCategoryCode.map { String(describing: $0) }

            print("Recent transaction: \(transaction.transactionDescription), \(transaction.transactionAmount.amount), \(transaction.transactionDate)")

            // Capture FinanceKit metadata at fetch time. Account/MCC-description
            // fields are unknown here and will be patched in by
            // `prepPrefetchedTransactions` once accounts are matched.
            let metadataJSON = WalletMetadata(from: transaction).toJSONString()

            let t = Transaction(
                id: transaction.id.uuidString,
                account: "",
                payee: transaction.transactionDescription,
                amount: amount,
                date: transaction.transactionDate,
                lm_id: "",
                lm_account: "",
                notes: transaction.status == .booked ? "booked" : "pending",
                category: "",
                type: String(describing: transaction.transactionType),
                accountID: transaction.accountID.uuidString,
                status: "",
                isPending: transaction.status == .booked ? false : true,
                sync: .pending,
                lm_category_id: "",
                lm_category_name: "",
                category_id: category_id,
                category_name: "", // leave this blank so we don't have to touch the MCC code file until these transactions are prepped in SyncBroker
                walletMetadataJSON: metadataJSON
            )
            t.addHistory(note: "Created from recent", source: logPrefix)
            transactionsFound.append(t)
        }
        print("returning \(transactionsFound.count) transactions")
        
        return transactionsFound
    }
    
    /*
     this is meant to fetch the latest transactions
     called only from SyncBroker
     */
    func refreshWalletTransactionsForAccounts(accounts:[Account], logPrefix: String="") async throws -> [Transaction] {
        print("refreshWalletTransactionsForAccounts called with \(accounts.count) accounts, isBackgroundExtension: \(isBackgroundExtension)")
        
        // Check if we have authorization to access FinanceKit data. The
        // extension inherits the app's authorization and has no UI to prompt
        // with, so it only reads the status; the app may prompt while it's
        // still undetermined.
        let access = isBackgroundExtension ? await accessStatus() : await requestAccess()
        if access != .authorized {
            print("FinanceKit access not available. Status: \(access)")
        }
        try requireAccess(access)
        
        // Convert all account string IDs to UUIDs, filtering out any invalid UUIDs
        let accountUUIDSet = Set(accounts.compactMap { UUID(uuidString: $0.id) })
        
        // Check if we have any valid account UUIDs
        guard !accountUUIDSet.isEmpty else {
            print("No valid account UUIDs found")
            return []
        }

        //print("Processing \(accountUUIDs.count) valid account UUIDs")

        // pick a date one month in the past
        let calendar = Calendar.current
        let endDate = Date()
        let startDate = calendar.date(byAdding: .day, value: -7, to: endDate)!
        
        let sortDescriptor = SortDescriptor(\FinanceKit.Transaction.transactionDate, order: .reverse)
        // Avoid including a dynamic "IN" list in the predicate; fetch by date and filter in Swift.
        let query = TransactionQuery(
            sortDescriptors: [sortDescriptor],
            predicate: #Predicate<FinanceKit.Transaction> { transaction in
                transaction.transactionDate >= startDate &&
                transaction.transactionDate <= endDate
            }
        )

        print("Executing FinanceStore query for date range \(startDate) to \(endDate)")

        // Wrap the FinanceStore call in a try-catch to handle potential authorization issues
        var transactions: [FinanceKit.Transaction]
        do {
            transactions = try await FinanceStore.shared.transactions(query: query)
            print("refreshWalletTransactionsForAccounts got \(transactions.count) transactions (pre-filter) for date range")
        } catch {
            print("Failed to fetch transactions from FinanceStore: \(error.localizedDescription)")
            // Recorded up front; a successful retry below overwrites it.
            WalletFetchStatus.recordFailure(error.localizedDescription)

            // If we're in a background extension and the error seems to be authorization-related, 
            // try to wait a bit and retry once
            if isBackgroundExtension {
                print("Retrying FinanceStore call in background extension context...")
                do {
                    // Wait a short time for authorization to be established
                    try await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
                    transactions = try await FinanceStore.shared.transactions(query: query)
                    print("Retry successful: got \(transactions.count) transactions")
                } catch {
                    print("Retry also failed: \(error.localizedDescription)")
                    throw NSError(domain: "AppleWallet", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to fetch transactions from FinanceStore after retry: \(error.localizedDescription)"])
                }
            } else {
                throw NSError(domain: "AppleWallet", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to fetch transactions from FinanceStore: \(error.localizedDescription)"])
            }
        }
        WalletFetchStatus.recordSuccess()

        // Filter the fetched transactions by the allowed accounts
        let filteredTransactions = transactions.filter { accountUUIDSet.contains($0.accountID) }
        print("Filtered[x] to \(filteredTransactions.count) transactions for \(accountUUIDSet.count) accounts")

        var transactionsFound: [Transaction] = []
        
        for transaction in filteredTransactions {
            let account = accounts.first(where: { $0.id == transaction.accountID.uuidString })
            let accountName = account?.name ?? ""
            let syncBalanceOnly = account?.syncBalanceOnly ?? false
            print("refreshWalletTransactionsForAccounts: \(accountName) = \(syncBalanceOnly)")
            var amount = (transaction.transactionAmount.amount as NSDecimalNumber).doubleValue
            if transaction.creditDebitIndicator == .credit {
                amount = amount * -1
            }
            //print(transaction)
            let category_id = transaction.merchantCategoryCode.map { String(describing: $0) }
            let category_name = category_id.flatMap { getMCCDescription(for: $0) }
            
            //print("refreshWalletTransactionsForAccounts \(payeeDescription) \(transaction.status)=\(isPending)")
            //print("refreshWalletTransactionsForAccounts \(transaction.transactionDescription) cat_id=\(category_id ?? "n/a"), cat_name=\(category_name ?? "n/a")")
            if(!syncBalanceOnly){
                print("Sync balance and transaction")
                let metadataJSON = WalletMetadata(
                    from: transaction,
                    accountDisplayName: account?.name,
                    institutionName: account?.institution_name,
                    merchantCategoryDescription: category_name
                ).toJSONString()

                let t = Transaction(
                    id: transaction.id.uuidString,
                    account: accountName,
                    payee: transaction.transactionDescription,
                    amount: amount,
                    date: transaction.transactionDate,
                    lm_id: "",
                    lm_account: "",
                    notes: transaction.status == .booked ? "booked" : "pending",
                    category: "",
                    type: String(describing: transaction.transactionType),
                    accountID: transaction.accountID.uuidString,
                    status: "",
                    isPending: transaction.status == .booked ? false : true,
                    sync: syncBalanceOnly ? .skipped : .pending,
                    lm_category_id: "",
                    lm_category_name: "",
                    category_id: category_id,
                    category_name: category_name,
                    walletMetadataJSON: metadataJSON
                )
                t.addHistory(note: syncBalanceOnly ? "Created from refresh, skipping sync" : "Created from refresh", source:logPrefix)
                transactionsFound.append(t)
            }else{
                print("Sync balance only")
            }
        }
        print("returning \(transactionsFound.count) transactions")
        
        return transactionsFound
    }
    
    private static func balanceAsOfDate(_ balance: AccountBalance) -> Date {
        switch balance.currentBalance {
        case .availableAndBooked(_, let booked):    return booked.asOfDate
        case .available(let available):             return available.asOfDate
        case .booked(let booked):                   return booked.asOfDate
        @unknown default:                           return Date.distantPast
        }
    }

    /// Finds each account's latest balance during one `getWalletAccounts()`
    /// run, with at most two FinanceKit queries however many accounts there
    /// are.
    ///
    /// The first query is the usual one: balances booked in the last 7 days.
    /// It used to be capped at 100 rows across *all* accounts with no sort
    /// order, so a busy account could crowd the others out. And
    /// `bookedSince` can't match a balance that has only an available leg.
    /// Accounts it misses fall back to one unfiltered query over the full
    /// balance history, run only when needed, keeping the newest record by
    /// as-of date.
    private final class BalanceLookup {
        private unowned let wallet: AppleWallet
        private var recent: [UUID: [AccountBalance]]?
        private var history: [UUID: [AccountBalance]]?
        private var historyError: Error?

        init(wallet: AppleWallet) {
            self.wallet = wallet
        }

        /// The account's latest balance and which query found it, or nil when
        /// FinanceKit has no balance for it at all. Throws only when the
        /// history query this account needed failed.
        func latest(for accountID: UUID) async throws -> (balance: AccountBalance, source: String)? {
            if recent == nil {
                let since = Calendar.current.date(byAdding: .day, value: -7, to: Date())!
                let query = AccountBalanceQuery(predicate: AccountBalanceQuery.predicate(bookedSince: since))
                do {
                    let balances = try await FinanceStore.shared.accountBalances(query: query)
                    recent = Dictionary(grouping: balances, by: \.accountID)
                    print("BalanceLookup: \(balances.count) balances booked in the last 7 days")
                } catch {
                    // Still worth trying the history query below.
                    wallet.log("FinanceKit 7-day balance query failed (\(error.localizedDescription)); falling back to the full balance history", level: 1)
                    recent = [:]
                }
            }
            if let latest = Self.newest(recent?[accountID]) {
                return (latest, "recent")
            }

            if history == nil {
                do {
                    let balances = try await FinanceStore.shared.accountBalances(query: AccountBalanceQuery())
                    history = Dictionary(grouping: balances, by: \.accountID)
                    wallet.log("balance history fallback: \(balances.count) balance records across \(history?.count ?? 0) accounts", level: 2)
                } catch {
                    historyError = error
                    history = [:]
                }
            }
            if let error = historyError {
                throw error
            }
            if let latest = Self.newest(history?[accountID]) {
                return (latest, "history")
            }
            return nil
        }

        private static func newest(_ balances: [AccountBalance]?) -> AccountBalance? {
            balances?.max { AppleWallet.balanceAsOfDate($0) < AppleWallet.balanceAsOfDate($1) }
        }
    }
    
    private func fetchTransactions() {
        Task {
            do {
                // Create date range for the past month
                let calendar = Calendar.current
                let endDate = Date()
                let startDate = calendar.date(byAdding: .month, value: -1, to: endDate)!
                
                let sortDescriptor = SortDescriptor(\FinanceKit.Transaction.transactionDate, order: .reverse)
                
                let query = TransactionQuery(sortDescriptors: [sortDescriptor], predicate: #Predicate<FinanceKit.Transaction>{transaction in
                    transaction.transactionDate >= startDate &&
                    transaction.transactionDate <= endDate
                }, limit: 1000, offset: 0)
                
                _ = try await FinanceStore.shared.transactions(query: query)
                //print("Fetched \(transactions.count) from \(startDate.formatted()) to \(endDate.formatted()):")
                //for transaction in transactions {
                    //print("- \(transaction.id) / \(transaction.accountID) \(String(describing: transaction.merchantName)): \(transaction.transactionAmount.amount)")
                    //print(transaction)
                //}
            } catch {
                print("Error fetching: \(error.localizedDescription)")
            }
        }
    }
}

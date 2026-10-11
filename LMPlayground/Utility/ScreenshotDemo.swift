//
//  ScreenshotDemo.swift
//  LMPlayground
//
//  Fake data for App Store screenshots. Launch a Debug build with
//  `-ScreenshotDemo` (see AppStore/screenshots.md) and the app runs on an
//  in-memory store seeded with made-up accounts, merchants, and categories.
//
//  The store is in-memory on purpose: the real container mirrors to the user's
//  private CloudKit database, so seeding it would push fake transactions to
//  every device on that iCloud account. In Release builds `isActive` is always
//  false and the seeding code is compiled out.
//

import Foundation
import SwiftData

enum ScreenshotDemo {
    static let isActive = Utility.isScreenshotDemo()

    /// Stands in for the Lunch Money `/me` call, which needs a real token.
    static let user = User(
        userName: "Alex Rivera",
        userEmail: "alex@example.com",
        userId: 1001,
        accountId: 2001,
        budgetName: "Rivera Household",
        primaryCurrency: "usd",
        apiKeyLabel: "Lunch Sync"
    )
}

#if DEBUG
extension ScreenshotDemo {
    static func makeContainer() -> ModelContainer {
        let configuration = ModelConfiguration(schema: Persistence.schema, isStoredInMemoryOnly: true)
        let container: ModelContainer
        do {
            container = try ModelContainer(for: Persistence.schema, configurations: [configuration])
        } catch {
            fatalError("ScreenshotDemo: could not create in-memory container: \(error)")
        }
        MainActor.assumeIsolated {
            seed(container.mainContext)
            // A simulator that has run the real app isn't a fresh install, so
            // the announcements sheet would cover the first screen.
            AnnouncementStore().markSeen(AnnouncementCatalog.all)
        }
        applySettings()
        return container
    }

    // MARK: settings

    /// The screens read these from the app group. Only reachable on a Debug
    /// build launched with the flag, so in practice only in the simulator.
    private static func applySettings() {
        guard let defaults = UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync") else { return }
        defaults.set(true, forKey: "enableBackgroundDelivery")
        defaults.set(false, forKey: "enableBackgroundJob")
        defaults.set(true, forKey: "autoImportTransactions")
        defaults.set(true, forKey: "categorize_incoming")
        defaults.set(0, forKey: SyncBroker.invalidCategoryMappingCountKey)
        // Drives the "Last updated: …" line under the transaction counts.
        WalletFetchStatus.recordSuccess(at: Date().addingTimeInterval(-4 * 60))
    }

    // MARK: seed data

    private struct DemoAccount {
        let id, name, type, lmID, lmName: String
        let balance: Double
    }

    private static let accounts = [
        DemoAccount(id: "6E1B2F4A-93C7-4D58-8A21-5F0C7B3E9D14", name: "Apple Card", type: "Credit", lmID: "184203", lmName: "Apple Card", balance: 1284.37),
        DemoAccount(id: "B47D0E92-1A3C-4F6B-9E85-2C7A6D1F0B38", name: "Apple Cash", type: "Cash", lmID: "184204", lmName: "Apple Cash", balance: 86.50),
        DemoAccount(id: "0F9C3A57-6B2E-4D81-A4C9-7E5B1D2F8A60", name: "Savings", type: "Savings", lmID: "184205", lmName: "High-Yield Savings", balance: 12450.00),
    ]

    /// Wallet category (MCC) → Lunch Money category. A nil LM category leaves
    /// the MCC unmapped, which shows as the badge on the category toolbar item.
    private static let categories: [(mcc: String, name: String, lm: (id: String, name: String)?)] = [
        ("5411", "Grocery Stores, Supermarkets", ("11", "Groceries")),
        ("5812", "Eating Places, Restaurants", ("12", "Dining Out")),
        ("5814", "Fast Food Restaurants", ("12", "Dining Out")),
        ("5499", "Misc. Food Stores", ("13", "Coffee")),
        ("4121", "Taxicabs and Limousines", ("14", "Transportation")),
        ("5541", "Service Stations", ("14", "Transportation")),
        ("5311", "Department Stores", ("15", "Shopping")),
        ("5942", "Book Stores", ("15", "Shopping")),
        ("7832", "Motion Picture Theaters", ("16", "Entertainment")),
        ("4511", "Airlines", ("17", "Travel")),
        ("4900", "Utilities", ("18", "Utilities")),
        ("5912", "Drug Stores and Pharmacies", ("19", "Health")),
        ("5200", "Home Supply Warehouse Stores", ("20", "Home")),
        ("7997", "Clubs, Country Clubs, Memberships", nil),
    ]

    private struct DemoTransaction {
        let payee: String
        let amount: Double
        let daysAgo: Int
        let account: Int          // index into `accounts`
        let mcc: String
        let sync: Transaction.SyncStatus
        var isPending = false
        var history: [String] = []
    }

    // Made-up merchants only, so no real brand appears on the store page.
    private static let transactions: [DemoTransaction] = [
        // Pending: today and yesterday.
        .init(payee: "Little Fern Coffee", amount: 6.75, daysAgo: 0, account: 0, mcc: "5499", sync: .pending, isPending: true),
        .init(payee: "Sunny Side Grocers", amount: 84.12, daysAgo: 0, account: 0, mcc: "5411", sync: .pending),
        .init(payee: "Zipline Rides", amount: 18.40, daysAgo: 1, account: 0, mcc: "4121", sync: .pending),
        .init(payee: "Harbor Street Tacos", amount: 23.50, daysAgo: 1, account: 1, mcc: "5812", sync: .pending),
        .init(payee: "Bright Pharmacy", amount: 14.29, daysAgo: 1, account: 0, mcc: "5912", sync: .pending),
        // Errors: shows the re-sync section.
        .init(payee: "Peak Fitness Club", amount: 49.00, daysAgo: 2, account: 0, mcc: "7997", sync: .never,
              history: ["Queued for sync", "Lunch Money rejected the request: category is required"]),
        .init(payee: "Lumen Cinemas", amount: 31.00, daysAgo: 3, account: 0, mcc: "7832", sync: .never,
              history: ["Queued for sync", "Lunch Money timed out; will retry"]),
        // Completed.
        .init(payee: "Maple & Rye Bistro", amount: 68.90, daysAgo: 2, account: 0, mcc: "5812", sync: .complete,
              history: ["Fetched from Wallet", "Queued for sync", "Synced to Lunch Money", "Category set to Dining Out"]),
        .init(payee: "Northgate Fuel", amount: 52.37, daysAgo: 3, account: 0, mcc: "5541", sync: .complete),
        .init(payee: "Sunny Side Grocers", amount: 127.45, daysAgo: 4, account: 0, mcc: "5411", sync: .complete),
        .init(payee: "Cedar Lane Books", amount: 24.99, daysAgo: 4, account: 0, mcc: "5942", sync: .complete),
        .init(payee: "Little Fern Coffee", amount: 5.25, daysAgo: 5, account: 1, mcc: "5499", sync: .complete),
        .init(payee: "Daily Bread Bakery", amount: 11.80, daysAgo: 5, account: 0, mcc: "5814", sync: .complete),
        .init(payee: "City Water & Power", amount: 96.14, daysAgo: 6, account: 0, mcc: "4900", sync: .complete),
        .init(payee: "Hearth Home Supply", amount: 143.62, daysAgo: 7, account: 0, mcc: "5200", sync: .complete),
        .init(payee: "Oak & Thread", amount: 78.00, daysAgo: 8, account: 0, mcc: "5311", sync: .complete),
        .init(payee: "Oak & Thread", amount: -32.00, daysAgo: 8, account: 0, mcc: "5311", sync: .complete),
        .init(payee: "Zipline Rides", amount: 22.10, daysAgo: 9, account: 0, mcc: "4121", sync: .complete),
        .init(payee: "Bluefin Airways", amount: 312.60, daysAgo: 10, account: 0, mcc: "4511", sync: .complete),
        .init(payee: "Harbor Street Tacos", amount: 19.75, daysAgo: 11, account: 1, mcc: "5812", sync: .complete),
        .init(payee: "Sunny Side Grocers", amount: 98.33, daysAgo: 11, account: 0, mcc: "5411", sync: .complete),
        .init(payee: "Little Fern Coffee", amount: 6.75, daysAgo: 12, account: 0, mcc: "5499", sync: .complete),
        .init(payee: "Northgate Fuel", amount: 47.08, daysAgo: 13, account: 0, mcc: "5541", sync: .complete),
        .init(payee: "Bright Pharmacy", amount: 22.50, daysAgo: 14, account: 0, mcc: "5912", sync: .complete),
        .init(payee: "Lumen Cinemas", amount: 27.00, daysAgo: 15, account: 0, mcc: "7832", sync: .complete),
        .init(payee: "Maple & Rye Bistro", amount: 54.20, daysAgo: 16, account: 0, mcc: "5812", sync: .complete),
        .init(payee: "Sunny Side Grocers", amount: 112.84, daysAgo: 18, account: 0, mcc: "5411", sync: .complete),
        .init(payee: "Cedar Lane Books", amount: 16.49, daysAgo: 19, account: 1, mcc: "5942", sync: .complete),
        .init(payee: "Daily Bread Bakery", amount: 9.40, daysAgo: 20, account: 0, mcc: "5814", sync: .complete),
        .init(payee: "Corner Market", amount: 12.30, daysAgo: 21, account: 1, mcc: "5411", sync: .skipped),
    ]

    @MainActor
    private static func seed(_ context: ModelContext) {
        for a in accounts {
            context.insert(Account(
                id: a.id, name: a.name, balance: a.balance, lm_id: a.lmID, lm_name: a.lmName,
                available: a.balance, institution_name: "Apple", institution_id: "apple",
                sync: true, accountType: a.type
            ))
        }

        var lmCategories: [String: LMCategory] = [:]
        var lmNameByMCC: [String: (id: String, name: String)] = [:]
        for c in categories {
            let trn = TrnCategory(mcc: c.mcc, name: c.name)
            if let lm = c.lm {
                let category = lmCategories[lm.id] ?? LMCategory(
                    id: lm.id, name: lm.name, descript: "",
                    exclude_from_budget: false, exclude_from_totals: false
                )
                lmCategories[lm.id] = category
                trn.set_lm_category(id: lm.id, name: lm.name, descript: "",
                                    exclude_from_budget: false, exclude_from_totals: false)
                lmNameByMCC[c.mcc] = lm
            }
            context.insert(trn)
        }
        lmCategories.values.forEach { context.insert($0) }

        let now = Date()
        for (index, t) in transactions.enumerated() {
            let account = accounts[t.account]
            // Spread the day's transactions across the afternoon.
            let date = Calendar.current.date(byAdding: .day, value: -t.daysAgo, to: now)!
                .addingTimeInterval(-Double(index % 5) * 2400)
            let lm = lmNameByMCC[t.mcc]
            let synced = t.sync == .complete
            // Stable UUID-shaped ids; "demo-…" strings would show on the detail screen.
            let id = String(format: "3D8F1C2A-5B7E-4A9D-B6C1-%012lX", 0x4E21_9A00_0000 + index * 7919)
            let transaction = Transaction(
                id: id,
                account: account.name,
                payee: t.payee,
                amount: t.amount,
                date: date,
                lm_id: synced ? String(2_418_550_312 + index * 37) : "",
                lm_account: account.lmID,
                category: categories.first { $0.mcc == t.mcc }?.name ?? "",
                type: t.amount < 0 ? "refund" : "pointOfSale",
                accountID: account.id,
                status: t.isPending ? "pending" : "booked",
                isPending: t.isPending,
                sync: t.sync,
                lm_category_id: lm?.id,
                lm_category_name: lm?.name,
                category_id: t.mcc,
                category_name: categories.first { $0.mcc == t.mcc }?.name,
                walletMetadataJSON: metadataJSON(id: id, t: t, account: account, date: date)
            )
            context.insert(transaction)
            for note in t.history {
                transaction.addHistory(note: note, source: "Demo")
            }
        }

        try? context.save()
    }

    private static func metadataJSON(id: String, t: DemoTransaction, account: DemoAccount, date: Date) -> String? {
        let iso = ISO8601DateFormatter().string(from: date)
        let payload = WalletMetadata.WalletPayload(
            transactionId: id,
            accountId: account.id,
            accountDisplayName: account.name,
            institutionName: "Apple",
            transactionDate: iso,
            postedDate: t.isPending ? nil : iso,
            status: t.isPending ? "pending" : "booked",
            isPending: t.isPending,
            transactionType: t.amount < 0 ? "refund" : "pointOfSale",
            creditDebitIndicator: t.amount < 0 ? "credit" : "debit",
            transactionDescription: t.payee.uppercased(),
            originalTransactionDescription: nil,
            merchantName: t.payee,
            merchantCategoryCode: t.mcc,
            merchantCategoryDescription: categories.first { $0.mcc == t.mcc }?.name,
            amount: WalletMetadata.Money(value: String(format: "%.2f", abs(t.amount)), currency: "USD"),
            foreignAmount: nil,
            foreignExchangeRate: nil
        )
        return WalletMetadata(source: "lunchsync", sourceVersion: nil, wallet: payload).toJSONString()
    }
}
#endif

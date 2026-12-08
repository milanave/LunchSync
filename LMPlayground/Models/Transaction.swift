import SwiftData
import Foundation

@Model
class Transaction: Identifiable {
    enum SyncStatus: String, Codable {
        case pending = "pending"
        case yes = "yes"
        case never = "never"
        case complete = "complete"
        case skipped = "skipped"
    }
    
    var id: String = ""
    var account: String = ""
    var accountID: String = ""
    var payee: String = ""
    var amount: Double = 0.0
    var date: Date = Date()
    var lm_id: String = ""
    var lm_account: String = ""
    var notes: String = ""
    var category: String = ""
    var type: String = ""
    var status: String = ""
    var isPending: Bool = false
    @Attribute(originalName: "sync") var syncStatus: String = SyncStatus.pending.rawValue
    var lm_category_id: String?
    var lm_category_name: String?
    var category_id: String?
    var category_name: String?
    /// JSON-encoded `WalletMetadata` captured at fetch time. Sent to LM as
    /// `custom_metadata` when the user has the corresponding setting on.
    var walletMetadataJSON: String?
    @Relationship(deleteRule: .cascade, inverse: \TransactionHistory.transaction) var histories: [TransactionHistory]?

    var sync: SyncStatus {
        get {
            return SyncStatus(rawValue: syncStatus) ?? .pending
        }
        set {
            syncStatus = newValue.rawValue
        }
    }
    
    init(id: String,
         account: String,
         payee: String,
         amount: Double,
         date: Date,
         lm_id: String,
         lm_account: String,
         notes: String = "",
         category: String = "",
         type: String = "",
         accountID: String = "",
         status: String = "",
         isPending: Bool = false,
         sync: SyncStatus = .pending,
         lm_category_id: String? = nil,
         lm_category_name: String? = nil,
         category_id: String? = nil,
         category_name: String? = nil,
         walletMetadataJSON: String? = nil,
         histories: [TransactionHistory] = []
        ) {
        self.id = id
        self.account = account
        self.payee = payee
        self.amount = amount
        self.date = date
        self.lm_id = lm_id
        self.lm_account = lm_account
        self.notes = notes
        self.category = category
        self.type = type
        self.accountID = accountID
        self.status = status
        self.syncStatus = sync.rawValue
        self.isPending = isPending
        self.lm_category_id = lm_category_id ?? ""
        self.lm_category_name = lm_category_name ?? ""
        self.category_id = category_id ?? ""
        self.category_name = category_name ?? ""
        self.walletMetadataJSON = walletMetadataJSON
        self.histories = histories
    }

    func addHistory(note: String, source: String? = nil) {
        let history = TransactionHistory(date: Date(), note: note, source: source ?? "")
        history.transaction = self
        if histories == nil { histories = [] }
        histories?.append(history)
    }

    /// History note on rows that Import Historical Transactions added to the
    /// store. Their first insert asks Lunch Money to skip payee/amount/date
    /// duplicates, because a re-import can carry FinanceKit IDs that don't
    /// match what was synced earlier (feedback 77681c02).
    static let historicalImportNote = "Staged by Import Historical Transactions"

    /// True while the historical-import note is still the newest history entry
    /// and the row has no Lunch Money id, meaning no sync has handled it yet.
    /// Any sync outcome adds a later entry, so this turns off after the first
    /// attempt. A tie or a missing note fails safe: the row goes up as usual.
    var awaitingFirstSyncFromHistoricalImport: Bool {
        guard lm_id.isEmpty,
              let latest = histories?.max(by: { $0.date < $1.date }) else { return false }
        return latest.note == Self.historicalImportNote
    }

    /// Re-encode the stored wallet metadata JSON so `wallet.is_pending`
    /// matches `isPending`. Call after flipping the pending flag. No-op when
    /// there's no stored metadata or the flag already agrees.
    func refreshMetadataPendingFlag() {
        guard var metadata = WalletMetadata.from(jsonString: walletMetadataJSON),
              metadata.wallet.isPending != isPending else { return }
        metadata.wallet.isPending = isPending
        if let json = metadata.toJSONString() {
            walletMetadataJSON = json
        }
    }

    /// Category ID to send to LunchMoney API. Returns nil for Skip Mapping (lm_id="0") or empty,
    /// since the API expects nil/omitted for "no category" - sending 0 causes sync failures.
    var lmCategoryIdForAPI: Int? {
        guard let id = lm_category_id, !id.isEmpty, id != "0" else { return nil }
        return Int(id)
    }
}

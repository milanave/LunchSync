//
//  TransactionSectionsView.swift
//  LMPlayground
//
//  Every transaction status in one scrolling list, for the pane shown beside
//  MainView on a regular-width layout (iPhone Duo unfolded).
//

import Foundation
import SwiftUI
import SwiftData

extension Transaction {
    /// Shared with `TransactionListView` so both surfaces search identically.
    func matchesSearch(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        if payee.localizedCaseInsensitiveContains(trimmed) { return true }
        return String(format: "%.2f", abs(amount)).contains(trimmed)
    }
}

/// `TransactionListView` shows one filtered status at a time and is still what
/// the compact (folded) layout pushes from MainView's rows. This view exists
/// because a pane that is always on screen can't rely on the user having picked
/// a filter first — it has to be useful before anyone touches it.
struct TransactionSectionsView: View {
    let wallet: Wallet

    @Environment(\.modelContext) private var modelContext

    @State private var pending: [Transaction] = []
    @State private var errored: [Transaction] = []
    @State private var completed: [Transaction] = []
    @State private var searchText: String = ""


    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var filteredPending: [Transaction] { pending.filter { $0.matchesSearch(searchText) } }
    private var filteredErrored: [Transaction] { errored.filter { $0.matchesSearch(searchText) } }
    private var filteredCompleted: [Transaction] { completed.filter { $0.matchesSearch(searchText) } }

    private var hasAnyMatch: Bool {
        !filteredPending.isEmpty || !filteredErrored.isEmpty || !filteredCompleted.isEmpty
    }

    var body: some View {
        List {
            pendingSection()
            errorSection()
            completedSection()
            if isSearching && !hasAnyMatch {
                // In the list rather than an overlay, so it can't cover the
                // activity-log link below it.
                Section {
                    ContentUnavailableView.search(text: searchText)
                }
            }
            activityLogFooter()
        }
        .searchable(text: $searchText, prompt: "Search by payee or amount")
        .navigationTitle("Transactions")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            refresh()
        }
    }

    private func activityLogFooter() -> some View {
        Section {
            EmptyView()
        } footer: {
            ActivityLogLink(wallet: wallet)
        }
    }

    // MARK: sections

    @ViewBuilder
    private func pendingSection() -> some View {
        if !filteredPending.isEmpty {
            Section {
                ForEach(filteredPending, id: \.id) { transaction in
                    TransactionRowView(transaction: transaction, wallet: wallet)
                }
            } header: {
                Text("^[\(pending.count) Transaction](inflect:true) Pending Sync")
                    .textCase(nil)
            }
        } else if !isSearching {
            // Pending is empty most of the time. Keep the section visible as a
            // zero state rather than dropping it: the count *is* the status, and
            // a section that silently vanishes reads as something broken.
            Section {
                Text("^[\(pending.count) Transaction](inflect:true) Pending Sync")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func errorSection() -> some View {
        if !filteredErrored.isEmpty {
            Section {
                ForEach(filteredErrored, id: \.id) { transaction in
                    TransactionRowView(transaction: transaction, wallet: wallet)
                }
            } header: {
                HStack {
                    Text("^[\(errored.count) Transaction Sync Error](inflect:true)")
                    Spacer()
                    // Re-queues every errored transaction, not just the ones
                    // matching the current search, which is why the count comes
                    // from `errored` rather than `filteredErrored`.
                    Button("Re-sync \(errored.count)") {
                        resyncErrored()
                    }
                    .buttonStyle(.borderless)
                }
                .textCase(nil)
            }
        }
    }

    @ViewBuilder
    private func completedSection() -> some View {
        if !filteredCompleted.isEmpty {
            Section {
                ForEach(filteredCompleted, id: \.id) { transaction in
                    TransactionRowView(transaction: transaction, wallet: wallet)
                }
            } header: {
                Text("^[\(completed.count) Transaction](inflect:true) Completed")
                    .textCase(nil)
            }
        }
    }

    // MARK: data

    private func refresh() {
        pending = wallet.getTransactionsWithStatus(.pending)
        errored = wallet.getTransactionsWithStatus(.never)
        // `.skipped` merges into completed: both are terminal states with no
        // further action for the user to take.
        completed = wallet.getTransactionsWithStatus([.complete, .skipped])
    }

    private func resyncErrored() {
        errored.forEach { transaction in
            wallet.setSyncStatus(newTrans: transaction, newStatus: .pending)
        }
        refresh()
    }
}

#Preview {
    let container = try! ModelContainer(for: Transaction.self)
    let context = container.mainContext
    let wallet = MockWallet(context: context, apiToken: "mock-token")

    return NavigationStack {
        TransactionSectionsView(wallet: wallet)
    }
    .modelContainer(container)
}

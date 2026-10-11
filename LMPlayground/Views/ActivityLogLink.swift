//
//  ActivityLogLink.swift
//  LMPlayground
//
//  The "Last updated: …" link that opens the activity log.
//

import Foundation
import SwiftUI
import SwiftData

/// Shared by MainView's transactions section (portrait and folded) and by
/// `TransactionSectionsView` (the unfolded landscape pane), so the two
/// presentations of the same link can't drift apart. Owns the 1-second timer
/// that re-ticks the relative time, and the fetch behind it.
///
/// The time shown is the last *successful* Wallet fetch (`WalletFetchStatus`),
/// not the newest log line: failed runs log too, which once let this read
/// "8 minutes ago" after weeks of denied FinanceKit access. When the newest
/// attempt failed, it says so.
struct ActivityLogLink: View {
    let wallet: Wallet

    @Environment(\.modelContext) private var modelContext

    /// Fallback for installs that haven't recorded a fetch outcome yet.
    @State private var lastLoggedSuccess: Date?
    @State private var timeUpdateTimer: Timer? = nil
    @State private var timeUpdateTrigger = Date()

    var body: some View {
        NavigationLink {
            LogListView(wallet: wallet)
        } label: {
            label
                .font(.subheadline)
                // On the label rather than the link: putting it on this view's
                // own root would rebuild the view each tick and kill the timer
                // that drives it. Each tick also re-reads WalletFetchStatus, so
                // a result from the background extension shows up here.
                .id(timeUpdateTrigger)
        }
        .onAppear {
            updateLastUpdated()
            timeUpdateTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                timeUpdateTrigger = Date()
            }
        }
        .onDisappear {
            timeUpdateTimer?.invalidate()
            timeUpdateTimer = nil
        }
    }

    @ViewBuilder
    private var label: some View {
        let lastSuccess = WalletFetchStatus.lastSuccess ?? lastLoggedSuccess
        if WalletFetchStatus.lastAttemptFailed, let failure = WalletFetchStatus.lastFailure {
            VStack(alignment: .leading, spacing: 2) {
                Label("Wallet fetch failed \(failure.formatted(.relative(presentation: .named))), \(niceDateFormat(failure))", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                if let lastSuccess {
                    Text("Last successful: \(lastSuccess.formatted(.relative(presentation: .named))), \(niceDateFormat(lastSuccess))")
                } else {
                    Text("No successful Wallet fetch recorded")
                }
            }
        } else if let lastSuccess {
            Text("Last updated: \(lastSuccess.formatted(.relative(presentation: .named))), \(niceDateFormat(lastSuccess))")
        } else {
            Text("Last updated: never")
        }
    }

    /// Only used until `WalletFetchStatus` has a value: the newest
    /// "Sync complete" line, which `fetchTransactions` logs only after the
    /// Wallet fetch succeeded. Other level-1 lines include failures.
    private func updateLastUpdated() {
        guard WalletFetchStatus.lastSuccess == nil else { return }
        var descriptor = FetchDescriptor<Log>(
            predicate: #Predicate<Log> { log in
                log.level == 1 && log.message.contains("Sync complete with")
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1

        lastLoggedSuccess = try? modelContext.fetch(descriptor).first?.date
    }

    private func niceDateFormat(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        } else {
            return date.formatted(date: .numeric, time: .shortened)
        }
    }
}

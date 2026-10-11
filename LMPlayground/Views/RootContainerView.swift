//
//  RootContainerView.swift
//  LMPlayground
//
//  Chooses between the single-pane layout and the two-pane layout used on a
//  regular-width canvas (iPhone Duo unfolded, iPad, landscape Max iPhones).
//

import Foundation
import SwiftUI
import SwiftData

/// Owns the `Wallet` so both panes share one instance. MainView used to create
/// it as a private `@StateObject`, which made it unreachable from the
/// transactions pane and meant it was torn down whenever the size class changed.
struct RootContainerView: View {
    let context: ModelContext
    let appDelegate: AppDelegate

    @StateObject private var wallet: Wallet
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(context: ModelContext, appDelegate: AppDelegate) {
        self.context = context
        self.appDelegate = appDelegate

        if Utility.isMockEnvironment() {
            _wallet = StateObject(wrappedValue: MockWallet(context: context, apiToken: "mock-token"))
        } else {
            var initialToken = ""
            do {
                initialToken = try Keychain().retrieveTokenFromKeychain()
            } catch {
                initialToken = ""
            }
            _wallet = StateObject(wrappedValue: Wallet(context: context, apiToken: initialToken))
        }
    }

    // Measured on iPhone Duo: 867x635 unfolded landscape (regular width) and
    // 382x644 folded (compact). The unfolded figure is the safe content area,
    // not the display's raw 951x669 — the system vertical bar takes ~84pt of
    // trailing inset.
    //
    // The size class alone isn't enough: unfolded *portrait* is also regular
    // width, but it's taller than it is wide, and there splitting would give two
    // cramped columns instead of one comfortable one. So the split is gated on
    // the canvas actually being landscape, and portrait keeps the single-pane
    // layout with the transactions section back in MainView.
    //
    // `ArrangementView` is iOS 27.1+; on an older OS this falls through to the
    // single pane, which is the pre-existing behavior.
    var body: some View {
        GeometryReader { proxy in
            if horizontalSizeClass == .regular,
               proxy.size.width > proxy.size.height,
               #available(iOS 27.1, *) {
                twoPane
            } else {
                mainPane
            }
        }
    }

    @available(iOS 27.1, *)
    private var twoPane: some View {
        ArrangementView {
            // Primary: MainView, on the leading edge — the higher level of the
            // hierarchy, which is where Apple's own split layouts put it. Each
            // pane is ~433pt against 382pt folded, so it widens by ~51pt across
            // the fold rather than reflowing.
            MainView(
                context: context,
                appDelegate: appDelegate,
                wallet: wallet,
                showsTransactionsSection: false
            )
            // A vertical bar here would sit on MainView's *trailing* edge —
            // which in this layout is the fold, not the edge of the display.
            // The HIG says controls belonging to a pane other than the trailing
            // one stay with that pane (Mail puts its list controls above the
            // leading pane), so the bar reverts to a horizontal one inside this
            // pane. Scoped deliberately: folded, MainView owns the whole display
            // and the vertical bar is correct, so it keeps it.
            .toolbarVerticalBehavior(.disabled)
            .splitArrangementLayoutRatio(0.5)
        } secondary: {
            // Secondary: the transactions pane, with its own NavigationStack so
            // a transaction's detail — and the activity log — push inside this
            // pane and leave MainView untouched.
            NavigationStack {
                TransactionSectionsView(wallet: wallet)
            }
        }
        .arrangementViewStyle(.split.axes(.horizontal))
    }

    private var mainPane: some View {
        MainView(context: context, appDelegate: appDelegate, wallet: wallet)
    }
}

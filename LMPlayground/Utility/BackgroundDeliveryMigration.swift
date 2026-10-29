//
//  BackgroundDeliveryMigration.swift
//  LMPlayground
//
//  One-time move off push-triggered Background Sync onto FinanceKit
//  background delivery. Checked at every launch until it fires: the first
//  launch that finds Background Sync on switches it off (and unregisters on
//  the push server), switches background delivery on, and MainView shows a
//  notice explaining the change. Users without Background Sync are left alone.
//
//  Both toggles stay in the Background Sync sheet, so users can switch back;
//  once the migration has fired it never runs again on that device.
//
//  Debug builds launched with `-ResetBackgroundDeliveryMigration` forget that
//  it fired, so the flow can be tested again.
//

import Foundation
import FinanceKit

enum BackgroundDeliveryMigration {
    private static let doneKey = "background_delivery_migration_done"
    /// Read by MainView's alert; cleared when the user dismisses it.
    static let noticePendingKey = "background_delivery_notice_pending"

    /// Call before registering for remote notifications, so the launch-time
    /// re-registration in `didRegisterForRemoteNotificationsWithDeviceToken`
    /// already sees Background Sync off.
    static func runIfNeeded() {
        guard let defaults = UserDefaults(suiteName: "group.com.littlebluebug.AppleCardSync") else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ResetBackgroundDeliveryMigration") {
            defaults.removeObject(forKey: doneKey)
        }
        #endif
        guard !defaults.bool(forKey: doneKey), !ScreenshotDemo.isActive else { return }
        guard defaults.bool(forKey: "enableBackgroundJob") else { return }

        defaults.set(true, forKey: doneKey)
        defaults.set(false, forKey: "enableBackgroundJob")
        defaults.set(true, forKey: "enableBackgroundDelivery")
        FinanceStore.shared.enableBackgroundDelivery(for: [.transactions, .accounts, .accountBalances], frequency: .hourly)
        defaults.set(true, forKey: noticePendingKey)

        // Stop the server sending sync pushes to this device.
        if let token = defaults.string(forKey: "deviceToken"), !token.isEmpty {
            let frequency = defaults.integer(forKey: "backgroundJobFrequency")
            Task {
                _ = await PushAPI.registerForPushNotifications(deviceToken: token, active: false, frequency: frequency)
            }
        }
    }
}

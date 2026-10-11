//
//  SettingsView.swift
//  LMPlayground
//
//  Created by Bob Sanders on 10/31/24.
//  Updated 7/28/25, added new transaction settings

import SwiftUI
import SwiftData

struct SettingsView: View {
    @Binding var isPresented: Bool

    @StateObject private var announcementStore = AnnouncementStore()
		
    
    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
        
        //let is_test_flight = sharedDefaults.bool(forKey: "is_test_flight")
        let runStateString = Utility.getRunState()?.description ?? "unknown"
        return "\(version).\(build) (\(runStateString))"
    }
    private let storage = Storage()
    
    var body: some View {
        NavigationStack {
            VStack{
                List {
                   Section {
                         
                     NavigationLink {
                         InstructionsView()
                     } label: {
                         HStack {
                             Text("Instructions")
                         }
                     }
                     
                     NavigationLink {
                         ImportSettingsView()
                     } label: {
                         HStack {
                             Text("Import Settings")
                         }
                     }
                     
                     NavigationLink {
                         APIImportRulesView()
                     } label: {
                         HStack {
                             Text("API Import Rules")
                         }
                     }

                     NavigationLink {
                         APIVersionView()
                     } label: {
                         HStack {
                             Text("Lunch Money API")
                         }
                     }

                     NavigationLink {
                         CleanupView()
                     } label: {
                         HStack {
                             Text("Data removal rules")
                         }
                     }
                     
                     NavigationLink {
                         ShortcutsView()
                     } label: {
                         HStack {
                             Text("Shortcuts")
                         }
                     }

                     NavigationLink {
                         AnnouncementListView(announcements: AnnouncementCatalog.recent(25))
                             .navigationTitle("Announcements")
                             .onDisappear {
                                 announcementStore.markSeen(AnnouncementCatalog.recent(25))
                             }
                     } label: {
                         HStack {
                             Text("Announcements")
                         }
                     }
                 } footer: {
                    VStack(alignment: .center, spacing: 8) {
                         Text("Version \(appVersion)")
                             .font(.body)
                         Button {
                             if let url = URL(string: "https://www.littlebluebug.com") {
                                 UIApplication.shared.open(url)
                             }
                         } label: {
                             Text("https://www.littlebluebug.com")
                                 .font(.footnote)
                         }
                         Button {
                             if let url = URL(string: "mailto:support@littlebluebug.com") {
                                 UIApplication.shared.open(url)
                             }
                         } label: {
                             Text("support@littlebluebug.com")
                                 .font(.footnote)
                         }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                 }
            }
        }
        .navigationTitle("Settings")
        .navigationBarItems(trailing: Button("Done") {
            isPresented = false
        })
        }
    }
}

// MARK: Preview
#Preview {
    SettingsView(isPresented: .constant(true)) 
}

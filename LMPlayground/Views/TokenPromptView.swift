//
//  TokenPromptView.swift
//  LMPlayground
//
//  Created by Bob Sanders on 10/31/24.
// 337f665be832d9e0e999248275ae4998628c7464756067e903
import SwiftUI
import SwiftData

struct TokenPromptView: View {
    @Environment(\.dismiss) private var dismiss
    
    @Binding var isPresented: Bool
    @Binding var apiToken: String
    let onSave: () -> Void
    let allowDismissal: Bool
    
    @State private var isVerifying = false
    @State private var isTokenValid = false
    @State private var verificationError: String?
    @State private var statusText: String = ""
    @State private var verifiedUsername: String?
    @State private var verifiedBudgetname: String?
    
    
    private let keychain = Keychain()
    
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .center, spacing: 12) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 40))
                            .foregroundColor(.accentColor)
                            .padding(.bottom, 4)
                        
                        Text("LunchMoney API Token")
                            .font(.headline)
                        
                        Text("Connect to your LunchMoney account by entering your API token below.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                
                Section {
                    TextEditor(text: $apiToken)
                        .font(.system(.body, design: .monospaced))
                        .frame(height: 80)
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disableAutocorrection(true)
                        .onChange(of: apiToken) { _, newValue in
                            let withoutNewlines = newValue.replacingOccurrences(of: "\\R", with: "", options: .regularExpression)
                            let filtered = withoutNewlines.trimmingCharacters(in: .whitespaces)
                            if filtered != newValue {
                                apiToken = filtered
                            }
                        }
                        .onAppear {
                            UITextView.appearance().textContainer.lineBreakMode = .byTruncatingTail
                        }
                    

                } header: {
                    Text("API Token")
                } footer: {
                    if !isVerifying && !isTokenValid {
                        Link("Get your token at LunchMoney.app",
                             destination: URL(string: "https://my.lunchmoney.app/developers")!)
                            .font(.footnote)
                    }
                }
                
                Section {
                    HStack {
                        Button(action: verifyToken) {
                            if isVerifying {
                                HStack{
                                    ProgressView()
                                        .progressViewStyle(CircularProgressViewStyle())
                                    Text("Verifying...")
                                }
                            } else {
                                Text("Verify Token")
                            }
                        }
                        .disabled(apiToken.isEmpty || isVerifying)
                        
                        /*
                        if let username = verifiedUsername {
                            Spacer()
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text(username)
                                .foregroundColor(.secondary)
                        }
                        */
                        
                    }
                    
                    if let username = verifiedUsername {
                        HStack{
                            Text("    Account:")
                            Spacer()
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text(username)
                                .foregroundColor(.secondary)
                        }
                    }
                    if let budgetName = verifiedBudgetname {
                        HStack{
                            Text("    Budget:")
                            Spacer()
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text(budgetName)
                                .foregroundColor(.secondary)
                        }
                    }
                    Button("Save") {
                        do {
                            try keychain.storeTokenInKeychain(token: apiToken)
                        } catch {
                            verificationError = "Couldn't save the token to the Keychain. Please try again."
                            return
                        }
                        onSave()
                        dismiss()
                    }
                    .disabled(!isTokenValid)
                    
                    if let error = verificationError {
                        Text(error)
                            .foregroundColor(.red)
                            .font(.footnote)
                    }
                }
                /*
                #if DEBUG
                Section {
                    Button("Fill Test Token") {
                        apiToken = "337f665be832d9e0e999248275ae4998628c7464756067e903"
                    }
                    .foregroundColor(.accentColor)
                }
                #endif
                 */
            }
            .navigationBarTitleDisplayMode(.inline)

        }
        .interactiveDismissDisabled(!allowDismissal)
    }
    
    private func verifyToken() {
        isVerifying = true
        verificationError = nil
        isTokenValid = false
        verifiedUsername = nil
        verifiedBudgetname = nil
        
        //print("Verifying token: \(apiToken)")
        // Verifies against the API version selected in Settings, so a broken
        // v2 selection surfaces here rather than silently at sync time.
        let api = LunchMoneyServiceFactory.make(apiToken: apiToken)
        
        Task {
            do {
                let user = try await api.getUser()
                DispatchQueue.main.async {
                    isVerifying = false
                    isTokenValid = true
                    verifiedUsername = user.userName
                    verifiedBudgetname = user.budgetName
                }
            } catch {
                DispatchQueue.main.async {
                    isVerifying = false
                    verificationError = "Verification failed: \(error.localizedDescription)"
                    isTokenValid = false
                    verifiedUsername = nil
                    verifiedBudgetname = nil
                }
            }
        }
    }
}

struct TokenPromptView_Previews: PreviewProvider {
    static var previews: some View {
        TokenPromptView(
            isPresented: .constant(true),
            apiToken: .constant(""),
            onSave: {},
            allowDismissal: true
        )
    }
}


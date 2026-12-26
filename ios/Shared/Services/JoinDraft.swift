import SwiftUI

/// What someone last typed into a sign-up or sign-in form, so they never type it
/// twice: not after closing an invite halfway, and not after signing out.
///
/// Kept in the keychain because that is the one place the app, the iMessage app and
/// (on install) the App Clip can all pass it along. Never holds the password; that
/// is iCloud Keychain's job.
struct JoinDraft: Codable, Equatable {
    var name = ""
    var email = ""
    /// They have an account, so open the form on "sign in".
    var hasAccount = false

    static let keychainAccount = "join-draft"

    static func load() -> JoinDraft? {
        Keychain.data(for: keychainAccount)
            .flatMap { try? JSONDecoder().decode(JoinDraft.self, from: $0) }
    }

    func save() {
        guard !name.isEmpty || !email.isEmpty,
              let data = try? JSONEncoder().encode(self)
        else { return }
        Keychain.set(data, for: Self.keychainAccount)
    }

    static func forget() { Keychain.remove(keychainAccount) }
}

private struct RemembersJoinDraft: ViewModifier {
    @Binding var name: String
    @Binding var email: String
    let hasAccount: Bool?
    let onRestore: (JoinDraft) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard name.isEmpty, email.isEmpty, let draft = JoinDraft.load() else { return }
                name = draft.name
                email = draft.email
                onRestore(draft)
            }
            // Saved as they type, after a short pause: iOS can end the iMessage app
            // or App Clip without warning. A new keystroke cancels the wait.
            .task(id: [name, email, String(describing: hasAccount)]) {
                guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                let known = hasAccount ?? JoinDraft.load()?.hasAccount ?? false
                JoinDraft(name: name, email: email, hasAccount: known).save()
            }
    }
}

extension View {
    /// Fills the form from last time and keeps it saved while they type.
    /// Pass nil for `hasAccount` when the form can't tell; what's saved then stays.
    func remembersJoinDraft(
        name: Binding<String>,
        email: Binding<String>,
        hasAccount: Bool?,
        onRestore: @escaping (JoinDraft) -> Void = { _ in }
    ) -> some View {
        modifier(RemembersJoinDraft(name: name, email: email, hasAccount: hasAccount, onRestore: onRestore))
    }
}

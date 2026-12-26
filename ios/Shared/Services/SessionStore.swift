import Foundation
import Observation

/// Port of `AuthContext.tsx`.
///
/// Keeps the signed-in user, refreshes the ID token before it lapses, and applies
/// the same sliding 100-day activity window the web client enforces.
@MainActor
@Observable
final class SessionStore {
    private(set) var session: AuthSession?
    /// True until the keychain has been checked, so the UI doesn't flash "signed out".
    private(set) var isRestoring = true

    private let auth: AuthClient?
    private let adminUids: [String]
    private var refreshTask: Task<AuthSession?, Never>?

    private static let keychainAccount = "session"
    private static let lastActivityKey = "mm-auth-last-activity"
    private static let sessionWindow: TimeInterval = 100 * 24 * 60 * 60

    init() {
        if let config = AppConfig.firebase {
            auth = AuthClient(config: config)
            adminUids = config.adminUids
        } else {
            auth = nil
            adminUids = []
        }

        TokenBroker.shared.setProvider { [weak self] in
            try await self?.tokenForRequest()
        }
    }

    // MARK: - Derived state

    var uid: String? { session?.uid }
    var email: String? {
        guard let email = session?.email, !email.isEmpty else { return nil }
        return email
    }

    var displayName: String? {
        guard let name = session?.displayName, !name.isEmpty else { return nil }
        return name
    }

    /// Best available label for RSVP rows and prefilled name fields. Never the whole
    /// email address, because these names are public. Same rule as the web's
    /// `accountDisplayName`.
    var preferredName: String {
        if let displayName { return displayName }
        // "jane.doe@example.com" becomes "Jane Doe".
        let local = email?.split(separator: "@").first ?? ""
        return local
            .split { "._-".contains($0) || $0.isWhitespace }
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    var isSignedIn: Bool { session != nil }

    /// UID listed in the bundled admin list — drives nav only.
    var isAdminListed: Bool {
        guard let uid = session?.uid else { return false }
        return adminUids.contains(uid)
    }

    /// `admin: true` on the ID token — the claim Firestore rules actually check.
    var hasAdminClaim: Bool {
        guard let token = session?.idToken else { return false }
        return JWT.hasAdminClaim(token)
    }

    var isAdmin: Bool { isAdminListed || hasAdminClaim }

    // MARK: - Lifecycle

    /// Loads the session from the keychain. Call it again whenever the app or the
    /// iMessage app becomes active: they share one session, and this picks up a
    /// sign-in or sign-out made in the other.
    ///
    /// Stays off the network. The first request that needs a fresh token gets one.
    func restore() {
        if isRestoring {
            Keychain.moveToSharedGroup(Self.keychainAccount)
            Keychain.moveToSharedGroup(Self.lastActivityKey)
            Keychain.moveToSharedGroup(JoinDraft.keychainAccount)
        }
        defer { isRestoring = false }
        guard auth != nil else { return }
        guard let stored = storedSession() else {
            session = nil
            return
        }

        // Sliding window: a session idle past 100 days is dropped.
        guard isActivityWindowValid else {
            clear()
            return
        }

        session = stored
        touchActivity()
    }

    func signIn(email: String, password: String) async throws {
        guard let auth else { throw FirebaseError(message: "Firebase isn't configured.") }
        let session = try await auth.signIn(email: email, password: password)
        persist(session)
        rememberAccount(session)
        touchActivity()
    }

    func register(email: String, password: String, displayName: String) async throws {
        guard let auth else { throw FirebaseError(message: "Firebase isn't configured.") }
        let session = try await auth.register(
            email: email,
            password: password,
            displayName: displayName
        )
        persist(session)
        rememberAccount(session)
        touchActivity()
    }

    func signOut() {
        clear()
    }

    /// Deletes the Auth user and drops the local session. Call
    /// `DataStore.erasePersonalData` first — once the account is gone there is no
    /// way back in to finish the cleanup.
    func deleteAccount() async throws {
        guard let auth else { throw FirebaseError(message: "Firebase isn't configured.") }
        guard let token = await validIdToken() else {
            throw FirebaseError(message: "Your session expired. Sign in again to delete your account.")
        }
        try await auth.deleteAccount(idToken: token)
        clear()
        JoinDraft.forget()
    }

    /// Returns a token that is valid for at least another minute, refreshing if needed.
    /// Concurrent callers share one refresh instead of racing.
    func validIdToken() async -> String? {
        guard let auth, let current = session else { return nil }
        guard current.isExpiringSoon else { return current.idToken }

        if let inFlight = refreshTask {
            return await inFlight.value?.idToken
        }

        let task = Task { [auth, current] () -> AuthSession? in
            let result: Result<AuthSession, Error>
            do {
                result = .success(try await auth.refresh(current))
            } catch {
                result = .failure(error)
            }
            return finishRefresh(of: current, result)
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result?.idToken
    }

    /// The token to attach to a request, or nil when signed out. Throws when there's
    /// a session but no usable token: sent without one, the request would succeed
    /// and quietly leave out everything only members can see.
    private func tokenForRequest() async throws -> String? {
        let token = await validIdToken()
        if token == nil, session != nil {
            throw FirebaseError(message: "Couldn't reach Midland Meetups. Check your connection and try again.")
        }
        return token
    }

    /// Re-reads profile fields after they change server side.
    func refreshProfile() async {
        guard let auth, let token = await validIdToken() else { return }
        guard let profile = try? await auth.lookup(idToken: token) else { return }
        guard var current = session else { return }
        current.email = profile.email
        current.displayName = profile.displayName
        persist(current)
    }

    /// Called when the app comes back to the foreground.
    func touchActivity() {
        // In the keychain beside the session it governs, so using either the app
        // or the iMessage app keeps both signed in.
        let stamp = String(Date().timeIntervalSince1970)
        Keychain.set(Data(stamp.utf8), for: Self.lastActivityKey)
    }

    // MARK: - Storage

    private var isActivityWindowValid: Bool {
        let stamp = Keychain.data(for: Self.lastActivityKey)
            .flatMap { String(data: $0, encoding: .utf8) }
            .flatMap(Double.init)
        // Builds before the iMessage app kept the stamp in UserDefaults.
        let last = stamp ?? UserDefaults.standard.double(forKey: Self.lastActivityKey)
        // No stamp yet (fresh install over an old session) — start the window now.
        guard last > 0 else { return true }
        return Date().timeIntervalSince1970 - last < Self.sessionWindow
    }

    private func persist(_ session: AuthSession) {
        self.session = session
        if let data = try? JSONEncoder().encode(session) {
            Keychain.set(data, for: Self.keychainAccount)
        }
    }

    /// So a form shown after signing out only needs the password.
    private func rememberAccount(_ session: AuthSession) {
        JoinDraft(name: session.displayName, email: session.email, hasAccount: true).save()
    }

    private func storedSession() -> AuthSession? {
        Keychain.data(for: Self.keychainAccount)
            .flatMap { try? JSONDecoder().decode(AuthSession.self, from: $0) }
    }

    /// Settles a finished refresh. Someone may have signed out, or in as somebody
    /// else, while it was in flight, here or in the iMessage app. Then the keychain
    /// is right and the result is thrown away.
    private func finishRefresh(
        of started: AuthSession,
        _ result: Result<AuthSession, Error>
    ) -> AuthSession? {
        let stored = storedSession()
        guard let stored, stored.refreshToken == started.refreshToken else {
            session = stored
            return stored
        }
        switch result {
        case .success(let refreshed):
            persist(refreshed)
            return refreshed
        case .failure(let error):
            // Only when Firebase refused the token. Being offline isn't a sign-out.
            if let status = (error as? FirebaseError)?.status, [400, 401].contains(status) {
                clear()
            }
            return nil
        }
    }

    private func clear() {
        session = nil
        Keychain.remove(Self.keychainAccount)
        Keychain.remove(Self.lastActivityKey)
        UserDefaults.standard.removeObject(forKey: Self.lastActivityKey)
    }
}

import Foundation

/// Invite links: `https://<domain>/invite/<eventId>` — one per event, and the
/// same URL the web app serves (`src/lib/invite.ts`).
///
/// What opens it depends on the device: the App Clip on an iPhone without the
/// app, this app (as a universal link) on one with it, and the web page on
/// Android and desktop.
enum InviteLink {
    /// The site that hosts invite links. Set once as the `INVITE_DOMAIN` build
    /// setting; it reaches here through Info.plist and reaches the associated
    /// domains through the entitlements files.
    static let domain: String = {
        let raw = Bundle.main.object(forInfoDictionaryKey: "InviteDomain") as? String ?? ""
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }()

    /// False until `INVITE_DOMAIN` is set to the real site: links would go nowhere.
    static var isConfigured: Bool { !domain.isEmpty && !domain.hasSuffix(".example") }

    static func url(forEventId id: String) -> URL? {
        guard !domain.isEmpty, !id.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = domain
        components.path = "/invite/\(id)"
        return components.url
    }

    /// Pulls the event id out of an invite URL; nil for anything else.
    static func eventId(from url: URL) -> String? {
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count == 2, parts[0] == "invite" else { return nil }
        let id = parts[1]
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        guard !id.isEmpty, id.count <= 128,
              id.unicodeScalars.allSatisfy(allowed.contains)
        else { return nil }
        return id
    }
}

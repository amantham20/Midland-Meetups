import Foundation
import Observation

/// What the SwiftUI side can ask of `MessagesViewController`.
@MainActor
@Observable
final class MessagesRouter {
    /// False shows the event list, true the event open in `InviteModel`.
    var showsInvite = false
    /// Compact is too short for the RSVP form, and there's no room for a keyboard.
    var isExpanded = false
    var errorMessage = ""

    @ObservationIgnored var sendCard: (_ event: MeetupEvent, _ going: Int, _ note: String?) -> Void = { _, _, _ in }
    @ObservationIgnored var sendLink: (MeetupEvent) -> Void = { _ in }
    @ObservationIgnored var expand: () -> Void = {}
}

extension MeetupEvent {
    /// Worth inviting someone to: live, still on, and not over.
    var isSendable: Bool {
        approved && status != .canceled && date >= EventDates.todayISO
    }
}

/// The events this person could invite someone to: upcoming, not canceled, and
/// visible to them under the same audience rules as the Happenings tab.
@MainActor
@Observable
final class EventBoard {
    private(set) var events: [MeetupEvent] = []
    private(set) var goingCounts: [String: Int] = [:]
    /// Audience group slug to display name. Empty when signed out.
    private(set) var groupNames: [String: String] = [:]
    private(set) var hasLoaded = false
    private(set) var error: String?

    private var loads = 0
    private let client: FirestoreClient? = AppConfig.firebase.map(FirestoreClient.init(config:))

    func load(session: SessionStore) async {
        defer { hasLoaded = true }
        guard let client else {
            error = "This build isn't connected to Midland Meetups yet."
            return
        }
        loads += 1
        let load = loads
        do {
            let approved = try await client.run(
                FirestoreQuery("events")
                    .whereEqualTo("approved", .boolean(true))
                    .order(by: "date")
            ).map(MeetupEvent.init(document:))

            // Groups are readable only when signed in. Without them, tagged
            // events stay hidden, which is the safe way to be wrong.
            var groups: [AudienceGroup] = []
            if session.isSignedIn {
                groups = ((try? await client.list("groups")) ?? []).map(AudienceGroup.init(document:))
            }

            // Signing in or out starts another load; this one is then out of date.
            guard load == loads else { return }
            groupNames = Audience.nameMap(groups)
            events = Audience.filter(
                approved.filter(\.isSendable),
                userEmail: session.email,
                isAdmin: session.isAdmin,
                groups: groups
            )
            error = nil
        } catch {
            guard load == loads else { return }
            self.error = "Couldn't load events. Check your connection."
            return
        }

        if let rsvps = try? await client.list("rsvps").map(Rsvp.init(document:)) {
            goingCounts = Dictionary(
                rsvps.filter { $0.status == .going }.map { ($0.eventId, 1) },
                uniquingKeysWith: +
            )
        }
    }
}

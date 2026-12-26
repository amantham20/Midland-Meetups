import Foundation
import Observation

/// One invited event and its guest list — everything an invite screen needs,
/// without the main app's whole `DataStore`. Shared so the App Clip stays small
/// and the full app opens the same link the same way.
@MainActor
@Observable
final class InviteModel {
    enum Phase: Equatable {
        /// No invite link has arrived yet.
        case idle
        case loading
        case loaded(MeetupEvent)
        /// Missing, taken down, or not approved yet — a stranger can't tell
        /// which, and neither can we.
        case unavailable
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var rsvps: [Rsvp] = []
    private(set) var eventId: String?
    /// The answer being saved right now, so the screen can say so. In Messages,
    /// closing the sheet before it's sent would lose it.
    private(set) var saving: RsvpStatus?

    private var rsvpLoads = 0

    private let client: FirestoreClient? = AppConfig.firebase.map(FirestoreClient.init(config:))

    var event: MeetupEvent? {
        if case .loaded(let event) = phase { return event }
        return nil
    }

    var going: [Rsvp] { rsvps.filter { $0.status == .going } }

    func rsvp(for userId: String?) -> Rsvp? {
        guard let userId else { return nil }
        return rsvps.first { $0.userId == userId }
    }

    /// Entry point for an invocation URL (App Clip) or universal link (app).
    func open(_ url: URL) {
        guard let id = InviteLink.eventId(from: url) else {
            if phase == .idle { phase = .unavailable }
            return
        }
        open(eventId: id)
    }

    func open(eventId id: String) {
        eventId = id
        rsvps = []
        phase = .loading
        Task { await load() }
    }

    func reload() async {
        guard eventId != nil else { return }
        await load()
    }

    private func load() async {
        guard let client else {
            phase = .failed("This build isn't connected to Midland Meetups yet.")
            return
        }
        guard let id = eventId else { return }

        do {
            guard let document = try await client.get("events", id) else {
                if id == eventId { phase = .unavailable }
                return
            }
            guard id == eventId else { return }
            phase = .loaded(MeetupEvent(document: document))
            await loadRsvps()
        } catch let error as FirebaseError where error.status == 403 {
            // Exists but isn't public: pending approval.
            if id == eventId { phase = .unavailable }
        } catch {
            if id == eventId {
                phase = .failed("Couldn't open the invite — check your connection and try again.")
            }
        }
    }

    private func loadRsvps() async {
        guard let client, let id = eventId else { return }
        rsvpLoads += 1
        let load = rsvpLoads
        // A failed load keeps the list that's already on screen, and an older one
        // never replaces a newer one.
        guard
            let documents = try? await client.run(
                FirestoreQuery("rsvps").whereEqualTo("eventId", .string(id))
            ),
            id == eventId, load == rsvpLoads
        else { return }
        rsvps = documents.map(Rsvp.init(document:))
    }

    /// One RSVP document per user per event: `rsvps/{userId}_{eventId}`.
    /// Passing nil clears it.
    func setRsvp(userId: String, name: String, status: RsvpStatus?) async throws {
        guard let client, let id = eventId else {
            throw FirebaseError(message: "Open an invite first.")
        }
        // Clearing an answer counts as working on that answer.
        saving = status ?? rsvp(for: userId)?.status
        defer { saving = nil }

        let documentId = "\(userId)_\(id)"
        var saved: Rsvp?
        if let status {
            saved = try await client.merge("rsvps", documentId, fields: [
                "eventId": .string(id),
                "userId": .string(userId),
                "name": .string(name),
                "status": .string(status.rawValue),
                "updatedAt": .timestamp(Date()),
            ]).map(Rsvp.init(document:))
        } else {
            try await client.delete("rsvps", documentId)
        }

        guard id == eventId else { return }
        // From the write itself, so a failed reload can't make a saved answer
        // look unsaved.
        rsvps.removeAll { $0.id == documentId }
        if let saved { rsvps.append(saved) }
        await loadRsvps()
    }
}

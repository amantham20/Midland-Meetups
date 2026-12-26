import Foundation
import Observation

/// Port of `src/lib/firebase/data.ts`.
///
/// The web client keeps everything live with `onSnapshot`. Firestore's realtime
/// channel is gRPC-only, so over REST the app refreshes on appear, on pull-to-refresh,
/// and whenever it returns to the foreground, and re-reads immediately after its own
/// writes so the UI never lags behind an action the user just took.
@MainActor
@Observable
final class DataStore {
    var events: [MeetupEvent] = []
    /// The signed-in account's own submissions, pending ones included.
    var myEvents: [MeetupEvent] = []
    var rsvps: [Rsvp] = []
    var memories: [Memory] = []
    var squad: [SquadMember] = []
    var groups: [AudienceGroup] = []

    var eventsError: String?
    var myEventsError: String?
    var memoriesError: String?
    var squadError: String?

    /// Whose events `myEvents` holds — `nil` until the first load.
    private(set) var myEventsUserId: String?

    private(set) var hasLoadedFeed = false
    private(set) var isRefreshing = false

    private let client: FirestoreClient?

    init() {
        client = AppConfig.firebase.map(FirestoreClient.init(config:))
    }

    private func requireClient() throws -> FirestoreClient {
        guard let client else { throw FirebaseError(message: "Firebase isn't configured.") }
        return client
    }

    // MARK: - Public feeds

    /// Everything the signed-out board needs. `groups` is layered on separately
    /// because Firestore rules only expose it to signed-in users.
    func refreshFeed(signedIn: Bool) async {
        guard client != nil else {
            hasLoadedFeed = true
            return
        }
        isRefreshing = true
        defer {
            isRefreshing = false
            hasLoadedFeed = true
        }

        async let eventsTask: Void = loadEvents()
        async let rsvpsTask: Void = loadRsvps()
        async let memoriesTask: Void = loadMemories()
        async let squadTask: Void = loadSquad()
        _ = await (eventsTask, rsvpsTask, memoriesTask, squadTask)

        if signedIn {
            await loadGroups()
        } else {
            groups = []
        }
    }

    func loadEvents() async {
        guard let client else { return }
        do {
            let query = FirestoreQuery("events")
                .whereEqualTo("approved", .boolean(true))
                .order(by: "date")
            events = try await client.run(query).map(MeetupEvent.init(document:))
            eventsError = nil
        } catch {
            eventsError = "Couldn't load events. Check your connection and Firestore rules."
        }
    }

    /// Every event this account is responsible for — the ones it submitted plus
    /// the ones it's tagged as host on — approved or not; the pending ones show
    /// up in no other feed.
    ///
    /// Two single-field queries rather than one `OR`: each matches a clause the
    /// read rule can satisfy on its own, and neither needs a composite index.
    func loadMyEvents(userId: String) async {
        guard let client else { return }
        if myEventsUserId != userId {
            myEvents = []
            myEventsError = nil
        }
        defer { myEventsUserId = userId }
        do {
            let submitted = FirestoreQuery("events")
                .whereEqualTo("createdBy", .string(userId))
            let hosting = FirestoreQuery("events")
                .whereEqualTo("hostUserId", .string(userId))
            async let submittedDocs = client.run(submitted)
            async let hostingDocs = client.run(hosting)
            let documents = try await submittedDocs + hostingDocs

            var byId: [String: MeetupEvent] = [:]
            for document in documents {
                let event = MeetupEvent(document: document)
                byId[event.id] = event
            }
            // A soft-deleted event is still readable by the account that
            // submitted it — the rules key that off `createdBy`, not `approved`.
            // Nobody should be shown something an organizer deleted, its author
            // included.
            myEvents = byId.values
                .filter { !$0.deleted }
                .sorted { $0.date < $1.date }
            myEventsError = nil
        } catch {
            myEvents = []
            myEventsError = "Couldn't load your events."
        }
    }

    func loadRsvps() async {
        guard let client else { return }
        rsvps = ((try? await client.list("rsvps")) ?? []).map(Rsvp.init(document:))
    }

    func loadMemories() async {
        guard let client else { return }
        do {
            let query = FirestoreQuery("memories")
                .whereEqualTo("approved", .boolean(true))
                .order(by: "date", descending: true)
            memories = try await client.run(query).map(Memory.init(document:))
            memoriesError = nil
        } catch {
            memoriesError = "Couldn't load the archive."
        }
    }

    func loadSquad() async {
        guard let client else { return }
        do {
            let query = FirestoreQuery("squad").whereEqualTo("approved", .boolean(true))
            squad = try await client.run(query)
                .map(SquadMember.init(document:))
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            squadError = nil
        } catch {
            squadError = "Couldn't load the squad."
        }
    }

    /// Approved squad profiles linked to an Auth account — the people who can
    /// be tagged as a host. Profiles with no `userId` have no account to hand
    /// the event to, but their name can still be typed in.
    var hostCandidates: [HostCandidate] {
        squad
            .compactMap { member -> HostCandidate? in
                let name = member.name.trimmingCharacters(in: .whitespaces)
                guard let userId = member.userId, !userId.isEmpty, !name.isEmpty else {
                    return nil
                }
                return HostCandidate(userId: userId, name: name)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func loadGroups() async {
        guard let client else { return }
        guard let docs = try? await client.list("groups") else { return }
        groups = docs
            .map(AudienceGroup.init(document:))
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Submissions

    @discardableResult
    func submitEvent(
        title: String,
        host: String,
        hostUserId: String,
        date: String,
        time: String,
        location: String,
        description: String,
        userId: String,
        tags: [String]
    ) async throws -> String? {
        let client = try requireClient()
        let created = try await client.create(in: "events", fields: [
            "title": .string(title),
            "host": .string(host),
            "hostUserId": .string(hostUserId),
            "date": .string(date),
            "time": .string(time),
            "location": .string(location),
            "description": .string(description),
            "status": .string(EventStatus.confirmed.rawValue),
            "statusNote": .string(""),
            "approved": .boolean(false),
            "reminderSent": .boolean(false),
            "tags": .array(tags.map { .string($0) }),
            "createdBy": .string(userId),
            "createdAt": .timestamp(Date()),
        ])
        // The id is the event's invite link — see `InviteLink`.
        return created?.id
    }

    func submitMemory(title: String, author: String, text: String, userId: String) async throws {
        let client = try requireClient()
        try await client.create(in: "memories", fields: [
            "title": .string(title),
            "author": .string(author),
            "text": .string(text),
            "date": .string(EventDates.todayISO),
            "approved": .boolean(false),
            "createdBy": .string(userId),
            "createdAt": .timestamp(Date()),
        ])
    }

    /// One RSVP document per user per event: `rsvps/{userId}_{eventId}`.
    func setRsvp(eventId: String, userId: String, name: String, status: RsvpStatus?) async throws {
        let client = try requireClient()
        let documentId = "\(userId)_\(eventId)"

        guard let status else {
            try await client.delete("rsvps", documentId)
            await loadRsvps()
            return
        }

        try await client.merge("rsvps", documentId, fields: [
            "eventId": .string(eventId),
            "userId": .string(userId),
            "name": .string(name),
            "status": .string(status.rawValue),
            "updatedAt": .timestamp(Date()),
        ])
        await loadRsvps()
    }

    // MARK: - Reports

    /// Files a report against a piece of content or a member.
    ///
    /// Signed-in only: the rules stamp the report with `request.auth.uid`, which
    /// is what stops the collection being an open write endpoint. Whoever can't
    /// sign in gets the email route the Terms publish instead.
    func submitReport(
        target: ReportTarget,
        reason: ReportReason,
        details: String,
        userId: String,
        reporterEmail: String?,
        reporterName: String
    ) async throws {
        let client = try requireClient()
        try await client.create(in: "reports", fields: [
            "targetType": .string(target.type.rawValue),
            "targetId": .string(target.id),
            "targetLabel": .string(String(target.label.prefix(200))),
            "reason": .string(reason.rawValue),
            "details": .string(
                String(
                    details.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000)
                )
            ),
            "reportedBy": .string(userId),
            "reporterEmail": .string(Audience.normalizeEmail(reporterEmail)),
            "reporterName": .string(reporterName.trimmingCharacters(in: .whitespaces)),
            "status": .string(ReportStatus.open.rawValue),
            "createdAt": .timestamp(Date()),
        ])
    }

    func setReportStatus(id: String, status: ReportStatus) async throws {
        let client = try requireClient()
        try await client.merge("reports", id, fields: [
            "status": .string(status.rawValue),
            "updatedAt": .timestamp(Date()),
        ])
    }

    /// Clears a report out of the queue once it's been dealt with.
    func deleteReport(id: String) async throws {
        let client = try requireClient()
        try await client.delete("reports", id)
    }

    /// Deletes what a report points at, then closes the report out. Soft, like
    /// every other delete here: off the board for everyone immediately, with the
    /// document kept so the report doesn't outlive its own evidence.
    func deleteReportedContent(_ report: ContentReport) async throws {
        guard let collection = report.targetType.collection, !report.targetId.isEmpty else {
            throw FirebaseError(message: "That report isn't attached to anything to delete.")
        }
        try await softDelete(collection: collection, id: report.targetId)
        try await setReportStatus(id: report.id, status: .reviewed)
    }

    /// Hides what a report points at, then closes the report out. The usual
    /// first move on a report: off the board for everyone immediately, and
    /// still there to look at if the reporter or its author follows up.
    func hideReportedContent(_ report: ContentReport) async throws {
        guard let collection = report.targetType.collection, !report.targetId.isEmpty else {
            throw FirebaseError(message: "That report isn't attached to anything to hide.")
        }
        try await setContentPublished(
            collection: collection, id: report.targetId, published: false
        )
        try await setReportStatus(id: report.id, status: .reviewed)
    }

    // MARK: - Squad profile

    func submitSquadMember(
        name: String,
        occupation: String,
        age: String,
        gender: String,
        socialLink: String,
        bio: String,
        email: String,
        photoBase64: String,
        photoMimeType: String,
        userId: String
    ) async throws {
        let client = try requireClient()
        let email = Audience.normalizeEmail(email)
        try await client.create(in: "squad", fields: [
            "name": .string(name),
            "occupation": .string(occupation),
            "age": .string(age),
            "gender": .string(gender),
            "socialLink": .string(socialLink),
            "bio": .string(bio),
            "email": .string(email),
            // Email is the match key; stamp the uid alongside it.
            "userId": .string(email.isEmpty ? "" : userId),
            "photoBase64": .string(photoBase64),
            "photoMimeType": .string(photoMimeType.isEmpty ? "image/jpeg" : photoMimeType),
            "photoUrl": .string(""),
            "approved": .boolean(false),
            "createdBy": .string(userId),
            "createdAt": .timestamp(Date()),
        ])
    }

    /// Updates the profile matched to the signed-in email. `photoBase64 == nil`
    /// keeps whatever photo is already on the document.
    func updateMySquadProfile(
        memberId: String,
        userId: String,
        name: String,
        occupation: String,
        age: String,
        gender: String,
        socialLink: String,
        bio: String,
        email: String,
        photoBase64: String?,
        photoMimeType: String?
    ) async throws {
        let client = try requireClient()
        let email = Audience.normalizeEmail(email)

        var fields: [String: FirestoreValue] = [
            "name": .string(name),
            "occupation": .string(occupation),
            "age": .string(age),
            "gender": .string(gender),
            "socialLink": .string(socialLink),
            "bio": .string(bio),
            "email": .string(email),
            "userId": .string(email.isEmpty ? "" : userId),
            "createdBy": .string(email.isEmpty ? "" : userId),
            "updatedAt": .timestamp(Date()),
        ]
        if let photoBase64, !photoBase64.isEmpty {
            fields["photoBase64"] = .string(photoBase64)
            fields["photoMimeType"] = .string(photoMimeType ?? "image/jpeg")
        }

        try await client.merge("squad", memberId, fields: fields)
    }

    /// The profile this user may edit — matched by sign-in email, exactly as the
    /// Firestore rules do. Stamps `userId` when it's missing so the doc stays linked.
    func findEditableSquadProfile(userId: String, email: String?) async -> SquadMember? {
        guard let client else { return nil }
        let email = Audience.normalizeEmail(email)
        guard !email.isEmpty, !userId.isEmpty else { return nil }

        let query = FirestoreQuery("squad").whereEqualTo("email", .string(email))
        guard
            let docs = try? await client.run(query),
            let first = docs.first
        else { return nil }

        var member = SquadMember(document: first)
        if member.userId != userId {
            let stamped = try? await client.merge("squad", member.id, fields: [
                "userId": .string(userId),
                "createdBy": .string(userId),
                "updatedAt": .timestamp(Date()),
            ])
            if stamped != nil { member.userId = userId }
        }
        return member
    }

    // MARK: - Account deletion

    /// The byline left on content whose author has deleted their account.
    static let formerMemberName = "Former member"

    /// Clears this account out of Firestore, ahead of deleting the Auth user.
    ///
    /// Personal records — the squad profile and every RSVP — go outright, as do
    /// submissions still waiting on approval, which nobody else has ever seen.
    /// Content already on the board stays, because other people's plans hang off
    /// it, but the author comes off it: the byline becomes "Former member" and the
    /// uid link is cleared. What remains is `createdBy`, a uid that no longer
    /// resolves to an account.
    ///
    /// Must run while the ID token is still good — every deletion here is matched
    /// against `request.auth.uid` in `firestore.rules`.
    func erasePersonalData(userId: String, email: String?) async throws {
        let client = try requireClient()

        // `rsvps/{userId}_{eventId}` — deletable by the account that owns them.
        let rsvpDocs = try await client.run(
            FirestoreQuery("rsvps").whereEqualTo("userId", .string(userId))
        )
        for document in rsvpDocs {
            try await client.delete("rsvps", document.id)
        }

        // The profile carries the name, email, photo, bio and social link.
        if let profile = await findEditableSquadProfile(userId: userId, email: email) {
            try await client.delete("squad", profile.id)
        }

        try await eraseAuthoredEvents(client: client, userId: userId)
        try await eraseAuthoredMemories(client: client, userId: userId)

        myEvents = []
        myEventsUserId = nil
    }

    /// Submitted and hosted events, deduplicated the way `loadMyEvents` does it.
    private func eraseAuthoredEvents(client: FirestoreClient, userId: String) async throws {
        let submitted = FirestoreQuery("events").whereEqualTo("createdBy", .string(userId))
        let hosting = FirestoreQuery("events").whereEqualTo("hostUserId", .string(userId))
        async let submittedDocs = client.run(submitted)
        async let hostingDocs = client.run(hosting)
        let documents = try await submittedDocs + hostingDocs

        var byId: [String: MeetupEvent] = [:]
        for document in documents {
            let event = MeetupEvent(document: document)
            byId[event.id] = event
        }

        for event in byId.values {
            if !event.approved, event.createdBy == userId {
                try await client.delete("events", event.id)
            } else if event.hostUserId == userId {
                // Exactly the fields `hostEditableKeysOnly()` allows.
                try await client.merge("events", event.id, fields: [
                    "host": .string(Self.formerMemberName),
                    "hostUserId": .string(""),
                    "updatedAt": .timestamp(Date()),
                ])
            }
            // Approved and hosted by someone else: nothing here identifies you.
        }
    }

    private func eraseAuthoredMemories(client: FirestoreClient, userId: String) async throws {
        let documents = try await client.run(
            FirestoreQuery("memories").whereEqualTo("createdBy", .string(userId))
        )
        for document in documents {
            let memory = Memory(document: document)
            if memory.approved {
                // The byline is the only field the author rule lets them write.
                try await client.merge("memories", memory.id, fields: [
                    "author": .string(Self.formerMemberName),
                ])
            } else {
                try await client.delete("memories", memory.id)
            }
        }
    }

    // MARK: - Admin

    func fetchAllForAdmin() async throws -> AdminSnapshot {
        let client = try requireClient()
        async let events = client.list("events")
        async let memories = client.list("memories")
        async let squad = client.list("squad")
        async let groups = client.list("groups")
        // Deployments whose rules predate the reports collection must still get
        // their queue: an unreadable read lands as nil, which the view calls out
        // rather than passing off as an empty queue.
        async let reports = try? client.list("reports")
        let reportDocs = await reports

        return try await AdminSnapshot(
            events: events.map(MeetupEvent.init(document:))
                .sorted { $0.date > $1.date },
            memories: memories.map(Memory.init(document:))
                .sorted { $0.date > $1.date },
            squad: squad.map(SquadMember.init(document:))
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
            groups: groups.map(AudienceGroup.init(document:))
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
            reports: reportDocs?
                .map(ContentReport.init(document:))
                .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        )
    }

    /// Publishes a piece of content, or pulls it back off the board.
    ///
    /// Hiding flips `approved` to false, and that — not any client-side filter —
    /// is what makes it disappear for everyone: the public feeds query
    /// `approved == true` and the Firestore read rule enforces the same thing,
    /// so a hidden event or story can't be read by any member, in any audience
    /// group, on the app or the web. Only organizers and its author still see it.
    ///
    /// `hidden` records that an organizer pulled it rather than that it was
    /// never reviewed, which is what keeps a taken-down item out of the review
    /// queue instead of sitting there looking like a fresh submission.
    func setContentPublished(collection: String, id: String, published: Bool) async throws {
        let client = try requireClient()
        var fields: [String: FirestoreValue] = [
            "approved": .boolean(published),
            "hidden": .boolean(!published),
            "updatedAt": .timestamp(Date()),
        ]
        if published {
            // Publishing is also the way out of the deleted state, so approving
            // from the Deleted view can't leave a live document marked deleted.
            fields["deleted"] = .boolean(false)
            fields["deletedAt"] = .null
        }
        try await client.merge(collection, id, fields: fields)
    }

    func approve(collection: String, id: String) async throws {
        try await setContentPublished(collection: collection, id: id, published: true)
    }

    /// Deletes a document — rejecting a submission, or removing an event or Lore
    /// story from the board.
    ///
    /// A soft delete: it writes `approved: false` alongside the marker, so the
    /// content is gone for every member the moment this lands — the same
    /// server-side enforcement as hiding — but the row stays in Firestore.
    /// Nothing is destroyed on the organizer's tap, so a misfire costs a restore
    /// rather than the content itself.
    func softDelete(collection: String, id: String) async throws {
        let client = try requireClient()
        try await client.merge(collection, id, fields: [
            "approved": .boolean(false),
            "hidden": .boolean(true),
            "deleted": .boolean(true),
            "deletedAt": .timestamp(Date()),
            "updatedAt": .timestamp(Date()),
        ])
    }

    /// Brings a soft-deleted document back — as hidden, never straight onto the
    /// board, so restoring is never the same tap as republishing.
    func restore(collection: String, id: String) async throws {
        let client = try requireClient()
        try await client.merge(collection, id, fields: [
            "approved": .boolean(false),
            "hidden": .boolean(true),
            "deleted": .boolean(false),
            "deletedAt": .null,
            "updatedAt": .timestamp(Date()),
        ])
    }

    /// Removes the document from Firestore for good. The one operation here that
    /// destroys anything — offered only on content already soft-deleted.
    func purge(collection: String, id: String) async throws {
        let client = try requireClient()
        try await client.delete(collection, id)
    }

    /// Rejecting a submission soft-deletes it, matching `softDeleteDocument`.
    func reject(collection: String, id: String) async throws {
        try await softDelete(collection: collection, id: id)
    }

    /// Full edit of an event, for the host who submitted it or an admin —
    /// `updateEventDetails` on the web. `approved` and `createdBy` are never
    /// written, so a host can't self-approve or reassign an event.
    ///
    /// Pass `resetReminder` when the slot moved so the day-before push fires
    /// again for the new date.
    func updateEventDetails(
        eventId: String,
        title: String,
        host: String,
        hostUserId: String,
        date: String,
        time: String,
        location: String,
        description: String,
        status: EventStatus,
        statusNote: String,
        tags: [String],
        resetReminder: Bool
    ) async throws {
        let client = try requireClient()
        var fields: [String: FirestoreValue] = [
            "title": .string(title.trimmingCharacters(in: .whitespaces)),
            "host": .string(host.trimmingCharacters(in: .whitespaces)),
            "hostUserId": .string(hostUserId),
            "date": .string(date),
            "time": .string(time),
            "location": .string(location.trimmingCharacters(in: .whitespaces)),
            "description": .string(description.trimmingCharacters(in: .whitespaces)),
            "status": .string(status.rawValue),
            "statusNote": .string(statusNote.trimmingCharacters(in: .whitespacesAndNewlines)),
            "tags": .array(tags.map { .string($0) }),
            "updatedAt": .timestamp(Date()),
        ]
        if resetReminder {
            fields["reminderSent"] = .boolean(false)
        }
        try await client.merge("events", eventId, fields: fields)
    }

    @discardableResult
    func saveGroup(id: String?, name: String, emails: [String]) async throws -> String {
        let client = try requireClient()
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw FirebaseError(message: "Group name is required.") }

        let slug = Audience.slugify(name)
        let documentId = id ?? slug
        let emails = emails.map(Audience.normalizeEmail).filter { $0.contains("@") }

        try await client.merge("groups", documentId, fields: [
            "name": .string(name),
            "slug": .string(slug),
            "emails": .array(emails.map { .string($0) }),
            "updatedAt": .timestamp(Date()),
        ])
        return documentId
    }

    func deleteGroup(id: String) async throws {
        let client = try requireClient()
        try await client.delete("groups", id)
    }

    /// Admin edit of any squad member.
    ///
    /// The web build resolves email → Auth uid through a `firebase-admin` route;
    /// the app has no server, so it leaves `userId` alone. Ownership matching in
    /// `firestore.rules` is email-based, so editing stays correct either way.
    func adminUpdateSquadMember(
        memberId: String,
        name: String,
        occupation: String,
        age: String,
        gender: String,
        socialLink: String,
        bio: String,
        email: String,
        approved: Bool
    ) async throws {
        let client = try requireClient()
        var fields: [String: FirestoreValue] = [
            "name": .string(name),
            "occupation": .string(occupation),
            "age": .string(age),
            "gender": .string(gender),
            "socialLink": .string(socialLink),
            "bio": .string(bio),
            "email": .string(Audience.normalizeEmail(email)),
            "approved": .boolean(approved),
            "updatedAt": .timestamp(Date()),
        ]
        // Publishing clears the takedown marks, the same way setContentPublished
        // does. `hidden` is deliberately not derived from `approved` in the other
        // direction: an ordinary edit carries the profile's existing `approved`
        // through, so doing that would stamp every edit of a pending profile as
        // an organizer takedown and drop it out of the review queue.
        if approved {
            fields["hidden"] = .boolean(false)
            fields["deleted"] = .boolean(false)
            fields["deletedAt"] = .null
        }
        try await client.merge("squad", memberId, fields: fields)
    }
}

struct AdminSnapshot {
    var events: [MeetupEvent] = []
    var memories: [Memory] = []
    var squad: [SquadMember] = []
    var groups: [AudienceGroup] = []
    /// nil when the reports collection couldn't be read — usually rules that
    /// haven't been deployed yet. Not the same as "no reports".
    var reports: [ContentReport]?
}

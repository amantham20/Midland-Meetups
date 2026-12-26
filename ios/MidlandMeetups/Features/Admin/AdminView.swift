import SwiftUI

/// Port of `src/app/admin/page.tsx` — the approval queue, event status ticker
/// controls, and audience group management.
struct AdminView: View {
    @Environment(SessionStore.self) private var session
    @Environment(DataStore.self) private var data
    @Environment(ToastCenter.self) private var toasts

    @State private var snapshot = AdminSnapshot()
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var busyId: String?
    @State private var editingEvent: MeetupEvent?
    @State private var editingGroup: GroupDraft?
    @State private var pendingRejection: Rejection?
    @State private var pendingContentDeletion: ContentReport?
    @State private var pendingContentHide: ContentReport?
    @State private var pendingReportDismissal: ContentReport?
    @State private var pendingTakedown: Takedown?
    @State private var pendingDeletion: Takedown?
    @State private var pendingPurge: Takedown?

    // Something an organizer hid or deleted is not waiting on a decision — it
    // already got one. Keeping both out of the review queue is what stops them
    // reading like fresh submissions another organizer should approve.
    private var pendingEvents: [MeetupEvent] {
        snapshot.events.filter { $0.state == .pending }
    }
    private var pendingMemories: [Memory] {
        snapshot.memories.filter { $0.state == .pending }
    }
    private var pendingSquad: [SquadMember] {
        snapshot.squad.filter { $0.state == .pending }
    }
    private var openReports: [ContentReport] {
        (snapshot.reports ?? []).filter { $0.status == .open }
    }
    private var reviewedReports: [ContentReport] {
        (snapshot.reports ?? []).filter { $0.status == .reviewed }
    }

    /// Every document a report can point at, mapped to where it stands. A report
    /// outlives its target: a missing id means the content was purged, so a card
    /// stops offering to act on it, while `.deleted` and `.hidden` tell an
    /// organizer the takedown already happened.
    private var targetState: [String: ContentState] {
        var map: [String: ContentState] = [:]
        for event in snapshot.events { map[event.id] = event.state }
        for memory in snapshot.memories { map[memory.id] = memory.state }
        for member in snapshot.squad { map[member.id] = member.state }
        return map
    }
    /// Every event still on file, deleted ones held back for their own section.
    private var allEvents: [MeetupEvent] {
        snapshot.events.filter { !$0.deleted }.sorted { $0.date > $1.date }
    }
    /// Every Lore story, newest first — publish, hide and delete live here.
    private var allMemories: [Memory] {
        snapshot.memories.filter { !$0.deleted }.sorted { $0.date > $1.date }
    }
    /// Soft-deleted content of every kind, for the Deleted section.
    private var deletedEvents: [MeetupEvent] {
        snapshot.events.filter(\.deleted).sorted { $0.date > $1.date }
    }
    private var deletedMemories: [Memory] {
        snapshot.memories.filter(\.deleted).sorted { $0.date > $1.date }
    }
    private var deletedSquad: [SquadMember] {
        snapshot.squad.filter(\.deleted)
    }
    private var deletedCount: Int {
        deletedEvents.count + deletedMemories.count + deletedSquad.count
    }

    var body: some View {
        Screen {
            PageHeaderView(
                kicker: "Organizer tools",
                title: "Admin",
                lede: "Approve what comes in, keep the status ticker current, and manage who sees tagged events."
            )

            if !session.isAdmin {
                EmptyNote("This account isn't an organizer.")
            } else {
                if session.isAdminListed && !session.hasAdminClaim {
                    claimNotice
                }

                if isLoading {
                    EmptyNote("Loading the queue…")
                } else if let errorMessage {
                    EmptyNote(errorMessage)
                } else {
                    reportsSection
                    queueSections
                    statusSection
                    loreSection
                    deletedSection
                    groupsSection
                }
            }
        }
        .navigationTitle("Admin")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $editingEvent) { event in
            NavigationStack {
                EventEditSheet(
                    event: event,
                    groups: snapshot.groups,
                    myName: session.preferredName,
                    myUserId: session.uid ?? ""
                ) {
                    await load()
                    await data.refreshFeed(signedIn: session.isSignedIn)
                }
            }
        }
        .sheet(item: $editingGroup) { draft in
            NavigationStack {
                GroupEditorSheet(
                    draft: draft,
                    squad: snapshot.squad,
                    onSave: { name, emails in await saveGroup(id: draft.id, name: name, emails: emails) },
                    onDelete: draft.isNew ? nil : { await deleteGroup(id: draft.id) }
                )
            }
        }
        .confirmationDialog(
            "Reject this submission?",
            isPresented: Binding(
                get: { pendingRejection != nil },
                set: { if !$0 { pendingRejection = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Reject", role: .destructive) {
                if let pendingRejection {
                    Task { await reject(pendingRejection) }
                }
            }
            Button("Cancel", role: .cancel) { pendingRejection = nil }
        } message: {
            Text("Rejecting takes \(pendingRejection?.label ?? "this submission") off the queue and out of sight. You'll find it under Deleted.")
        }
        .confirmationDialog(
            "Delete the reported content?",
            isPresented: Binding(
                get: { pendingContentDeletion != nil },
                set: { if !$0 { pendingContentDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let pendingContentDeletion {
                    Task { await deleteReportedContent(pendingContentDeletion) }
                }
            }
            Button("Cancel", role: .cancel) { pendingContentDeletion = nil }
        } message: {
            Text("\(pendingContentDeletion?.targetLabel ?? "The reported content") disappears for every member right away and the report is marked reviewed. The copy stays under Deleted until you purge it.")
        }
        .confirmationDialog(
            "Hide the reported content?",
            isPresented: Binding(
                get: { pendingContentHide != nil },
                set: { if !$0 { pendingContentHide = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Hide from everyone") {
                if let pendingContentHide {
                    Task { await hideReportedContent(pendingContentHide) }
                }
            }
            Button("Cancel", role: .cancel) { pendingContentHide = nil }
        } message: {
            Text("\(pendingContentHide?.targetLabel ?? "The reported content") comes off the board for every member and the report is marked reviewed. You can publish it again later.")
        }
        .confirmationDialog(
            pendingTakedown?.published == true ? "Publish this again?" : "Hide this from everyone?",
            isPresented: Binding(
                get: { pendingTakedown != nil },
                set: { if !$0 { pendingTakedown = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(pendingTakedown?.published == true ? "Publish" : "Hide from everyone") {
                if let pendingTakedown {
                    Task { await applyTakedown(pendingTakedown) }
                }
            }
            Button("Cancel", role: .cancel) { pendingTakedown = nil }
        } message: {
            Text(
                pendingTakedown?.published == true
                    ? "\(pendingTakedown?.label ?? "This") goes back on the board for everyone who can see it."
                    : "\(pendingTakedown?.label ?? "This") disappears for every member until you publish it again."
            )
        }
        .confirmationDialog(
            "Delete this?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let pendingDeletion {
                    Task { await removeContent(pendingDeletion) }
                }
            }
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("\(pendingDeletion?.label ?? "It") disappears for every member right away. The copy stays under Deleted until you purge it.")
        }
        .confirmationDialog(
            "Purge this from the database?",
            isPresented: Binding(
                get: { pendingPurge != nil },
                set: { if !$0 { pendingPurge = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Purge permanently", role: .destructive) {
                if let pendingPurge {
                    Task { await purgeContent(pendingPurge) }
                }
            }
            Button("Cancel", role: .cancel) { pendingPurge = nil }
        } message: {
            Text("This removes \(pendingPurge?.label ?? "it") from Firestore. This one can't be undone.")
        }
        .confirmationDialog(
            "Dismiss this report?",
            isPresented: Binding(
                get: { pendingReportDismissal != nil },
                set: { if !$0 { pendingReportDismissal = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Dismiss report", role: .destructive) {
                if let pendingReportDismissal {
                    Task { await dismissReport(pendingReportDismissal) }
                }
            }
            Button("Cancel", role: .cancel) { pendingReportDismissal = nil }
        } message: {
            Text("The report leaves the queue. Whatever it pointed at stays where it is.")
        }
    }

    // MARK: - Sections

    /// Reports members filed from the app. Open ones lead; the reviewed ones
    /// stay below as a record until an organizer clears them out.
    @ViewBuilder
    private var reportsSection: some View {
        SectionHeading(text: "Reports (\(openReports.count))")

        if snapshot.reports == nil {
            EmptyNote("Couldn't read the reports queue — deploy the current firestore.rules, which is what grants organizers access to it.")
        } else if openReports.isEmpty, reviewedReports.isEmpty {
            EmptyNote("No one has reported anything.")
        } else {
            if openReports.isEmpty {
                EmptyNote("Nothing open. Reviewed reports are below.")
            }
            ForEach(openReports) { report in
                reportCard(report)
            }
            if !reviewedReports.isEmpty {
                Text("Reviewed (\(reviewedReports.count))")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.muted)
                ForEach(reviewedReports) { report in
                    reportCard(report)
                }
            }
        }
    }

    private func reportCard(_ report: ContentReport) -> some View {
        let state = report.targetType.collection == nil
            ? nil : targetState[report.targetId]
        let targetExists = state != nil
        let isLive = state == .live
        let isOpen = report.status == .open

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ReportReason.label(for: report.reason))
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(reportSubtitle(report, state: state))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Text(isOpen ? "Open" : "Reviewed")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isOpen ? Theme.red : Theme.muted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background((isOpen ? Theme.red : Theme.muted).opacity(0.14))
                    .clipShape(Capsule())
            }

            if !report.details.isEmpty {
                Text(report.details)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Filed by \(report.reporterName.isEmpty ? "a member" : report.reporterName)"
                + (report.reporterEmail.isEmpty ? "" : " · \(report.reporterEmail)"))
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)

            HStack(spacing: 10) {
                Button {
                    Task { await setReportStatus(report, to: isOpen ? .reviewed : .open) }
                } label: {
                    Text(isOpen ? "Mark reviewed" : "Reopen")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.surface2)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(busyId == report.id)

                if targetExists, isLive {
                    Button {
                        pendingContentHide = report
                    } label: {
                        Text("Hide content")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Theme.surface2)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(busyId == report.id)
                }

                if targetExists, state != .deleted {
                    Button {
                        pendingContentDeletion = report
                    } label: {
                        Text("Delete content")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.red)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Theme.surface)
                            .clipShape(Capsule())
                            .overlay(Capsule().strokeBorder(Theme.red.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(busyId == report.id)
                }
            }

            Button {
                pendingReportDismissal = report
            } label: {
                Text("Dismiss report")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.muted)
            }
            .buttonStyle(.plain)
            .disabled(busyId == report.id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: 16, cornerRadius: Theme.radiusMedium)
        .opacity(busyId == report.id ? 0.6 : 1)
    }

    private func reportSubtitle(_ report: ContentReport, state: ContentState?) -> String {
        var parts = [report.targetType.label]
        if !report.targetLabel.isEmpty { parts.append(report.targetLabel) }
        if !report.targetId.isEmpty, state == nil { parts.append("content already gone") }
        switch state {
        case .hidden: parts.append("hidden from everyone")
        case .deleted: parts.append("deleted")
        case .pending: parts.append("not approved yet")
        case .live, nil: break
        }
        if let filed = report.createdAt {
            parts.append(filed.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }

    private var claimNotice: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Read-only admin")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Text("Your UID is on the admin list, but the ID token has no `admin` claim. Firestore rules also accept the bootstrap UID list, so writes may still work — if they're rejected, grant the claim from the web app's /admin page.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: 14, cornerRadius: Theme.radiusMedium)
    }

    @ViewBuilder
    private var queueSections: some View {
        SectionHeading(text: "Pending events (\(pendingEvents.count))")
        if pendingEvents.isEmpty {
            EmptyNote("Nothing waiting.")
        } else {
            ForEach(pendingEvents) { event in
                PendingCard(
                    title: event.title,
                    subtitle: "\(EventDates.formatShort(event.date)) · \(EventDates.formatTime(event.time)) · \(event.location)",
                    detail: event.description,
                    footnote: "Submitted by \(event.host)",
                    isBusy: busyId == event.id,
                    onApprove: { await approve(collection: "events", id: event.id) },
                    onReject: {
                        pendingRejection = Rejection(
                            collection: "events", id: event.id, label: "“\(event.title)”"
                        )
                    }
                )
            }
        }

        SectionHeading(text: "Pending lore (\(pendingMemories.count))")
        if pendingMemories.isEmpty {
            EmptyNote("Nothing waiting.")
        } else {
            ForEach(pendingMemories) { memory in
                PendingCard(
                    title: memory.title,
                    subtitle: "\(memory.author) · \(EventDates.formatShort(memory.date))",
                    detail: memory.text,
                    footnote: nil,
                    isBusy: busyId == memory.id,
                    onApprove: { await approve(collection: "memories", id: memory.id) },
                    onReject: {
                        pendingRejection = Rejection(
                            collection: "memories", id: memory.id, label: "“\(memory.title)”"
                        )
                    }
                )
            }
        }

        SectionHeading(text: "Pending squad (\(pendingSquad.count))")
        if pendingSquad.isEmpty {
            EmptyNote("Nothing waiting.")
        } else {
            ForEach(pendingSquad) { member in
                PendingCard(
                    title: member.name,
                    subtitle: [member.occupation, member.email].filter { !$0.isEmpty }.joined(separator: " · "),
                    detail: member.bio,
                    footnote: nil,
                    isBusy: busyId == member.id,
                    leading: { AnyView(SquadAvatar(member: member, size: 48)) },
                    onApprove: { await approve(collection: "squad", id: member.id) },
                    onReject: {
                        pendingRejection = Rejection(
                            collection: "squad", id: member.id, label: "\(member.name)'s profile"
                        )
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        SectionHeading(text: "All events")
            .padding(.top, 8)

        if allEvents.isEmpty {
            EmptyNote("No events yet.")
        } else {
            Text("Hiding takes an event off the board for every member at once. Deleting removes it for good.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(allEvents) { event in
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        editingEvent = event
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(event.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.ink)
                                    .multilineTextAlignment(.leading)
                                Text(EventDates.formatShort(event.date))
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.muted)
                                if !event.tags.isEmpty {
                                    TagChipsView(
                                        tags: event.tags,
                                        labels: Audience.nameMap(snapshot.groups)
                                    )
                                }
                                if !event.statusNote.isEmpty {
                                    Text(event.statusNote)
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.muted)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            Spacer(minLength: 0)
                            VStack(alignment: .trailing, spacing: 6) {
                                ContentStatePill(state: event.state)
                                StatusPill(status: event.status)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    moderationButtons(
                        for: event.state,
                        collection: "events",
                        id: event.id,
                        label: "“\(event.title)”"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface(padding: 14, cornerRadius: Theme.radiusMedium)
                .opacity(busyId == event.id ? 0.6 : 1)
            }
        }
    }

    /// Every Lore Letter story on file. Hiding pulls one off the archive for
    /// every member; deleting removes it for good.
    @ViewBuilder
    private var loreSection: some View {
        SectionHeading(text: "Lore Letter (\(allMemories.count))")
            .padding(.top, 8)

        if allMemories.isEmpty {
            EmptyNote("No stories yet.")
        } else {
            Text("Hiding takes a story off the archive for every member at once. Deleting removes it for good.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(allMemories) { memory in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(memory.title.isEmpty ? "Untitled" : memory.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(
                                "by \(memory.author.isEmpty ? "someone" : memory.author)"
                                    + (memory.date.isEmpty
                                        ? "" : " · \(EventDates.formatShort(memory.date))")
                            )
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                        ContentStatePill(state: memory.state)
                    }

                    if !memory.text.isEmpty {
                        Text(memory.text)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.ink.opacity(0.85))
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    moderationButtons(
                        for: memory.state,
                        collection: "memories",
                        id: memory.id,
                        label: "“\(memory.title)”"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface(padding: 14, cornerRadius: Theme.radiusMedium)
                .opacity(busyId == memory.id ? 0.6 : 1)
            }
        }
    }

    /// Everything an organizer deleted. It's already gone for every member —
    /// this is where it waits to be restored or purged for good.
    @ViewBuilder
    private var deletedSection: some View {
        SectionHeading(text: "Deleted (\(deletedCount))")
            .padding(.top, 8)

        if deletedCount == 0 {
            EmptyNote("Nothing deleted.")
        } else {
            Text("Already invisible to every member. Restore brings one back as hidden; purging is the only step that can't be undone.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(deletedEvents) { event in
                deletedCard(
                    title: event.title,
                    subtitle: "Event · \(EventDates.formatShort(event.date))",
                    collection: "events",
                    id: event.id
                )
            }
            ForEach(deletedMemories) { memory in
                deletedCard(
                    title: memory.title.isEmpty ? "Untitled" : memory.title,
                    subtitle: "Lore story · by \(memory.author.isEmpty ? "someone" : memory.author)",
                    collection: "memories",
                    id: memory.id
                )
            }
            ForEach(deletedSquad) { member in
                deletedCard(
                    title: member.name.isEmpty ? "Unnamed" : member.name,
                    subtitle: "Squad profile",
                    collection: "squad",
                    id: member.id
                )
            }
        }
    }

    private func deletedCard(
        title: String, subtitle: String, collection: String, id: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
            }
            moderationButtons(
                for: .deleted, collection: collection, id: id, label: "“\(title)”"
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(padding: 14, cornerRadius: Theme.radiusMedium)
        .opacity(busyId == id ? 0.6 : 1)
    }

    @ViewBuilder
    private var groupsSection: some View {
        HStack {
            SectionHeading(text: "Audience groups")
            Button {
                editingGroup = GroupDraft(id: nil, name: "", emails: [])
            } label: {
                Label("New", systemImage: "plus")
                    .font(.system(size: 14, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.blue)
        }
        .padding(.top, 8)

        if snapshot.groups.isEmpty {
            EmptyNote("No groups yet. Create one to invite a private audience.")
        } else {
            ForEach(snapshot.groups) { group in
                Button {
                    editingGroup = GroupDraft(id: group.id, name: group.name, emails: group.emails)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.ink)
                            Text("\(group.emails.count) member\(group.emails.count == 1 ? "" : "s") · \(group.slug)")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardSurface(padding: 14, cornerRadius: Theme.radiusMedium)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Wires the moderation pair to the confirmation dialogs, so every list
    /// stages the same four actions the same way.
    private func moderationButtons(
        for state: ContentState,
        collection: String,
        id: String,
        label: String
    ) -> some View {
        TakedownButtons(
            state: state,
            isBusy: busyId == id,
            onTogglePublished: {
                pendingTakedown = Takedown(
                    collection: collection,
                    id: id,
                    label: label,
                    published: state != .live
                )
            },
            onDelete: {
                pendingDeletion = Takedown(
                    collection: collection, id: id, label: label, published: false
                )
            },
            onRestore: {
                Task {
                    await restoreContent(
                        Takedown(
                            collection: collection,
                            id: id,
                            label: label,
                            published: false
                        )
                    )
                }
            },
            onPurge: {
                pendingPurge = Takedown(
                    collection: collection, id: id, label: label, published: false
                )
            }
        )
    }

    // MARK: - Actions

    private func load() async {
        guard session.isAdmin else {
            isLoading = false
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            snapshot = try await data.fetchAllForAdmin()
            errorMessage = nil
        } catch {
            errorMessage = "Couldn't load admin data. Your account needs admin access in Firestore rules."
        }
    }

    private func approve(collection: String, id: String) async {
        busyId = id
        defer { busyId = nil }
        do {
            try await data.approve(collection: collection, id: id)
            toasts.success("Approved.")
            await load()
            await data.refreshFeed(signedIn: session.isSignedIn)
        } catch {
            toasts.error((error as? LocalizedError)?.errorDescription ?? "Couldn't approve that.")
        }
    }

    private func reject(_ rejection: Rejection) async {
        pendingRejection = nil
        busyId = rejection.id
        defer { busyId = nil }
        do {
            try await data.reject(collection: rejection.collection, id: rejection.id)
            toasts.info("Rejected and deleted.")
            await load()
            await data.refreshFeed(signedIn: session.isSignedIn)
        } catch {
            toasts.error((error as? LocalizedError)?.errorDescription ?? "Couldn't reject that.")
        }
    }

    /// Takes something off the board for every member, or puts it back. Hiding
    /// is the reversible half of moderation — the document stays, so a mistake
    /// costs one tap and an open report keeps its evidence.
    private func applyTakedown(_ takedown: Takedown) async {
        pendingTakedown = nil
        busyId = takedown.id
        defer { busyId = nil }
        do {
            try await data.setContentPublished(
                collection: takedown.collection,
                id: takedown.id,
                published: takedown.published
            )
            toasts.success(
                takedown.published
                    ? "Published — it's back on the board."
                    : "Hidden from everyone."
            )
            await load()
            await data.refreshFeed(signedIn: session.isSignedIn)
        } catch {
            toasts.error(
                (error as? LocalizedError)?.errorDescription
                    ?? (takedown.published
                        ? "Couldn't publish that."
                        : "Couldn't hide that.")
            )
        }
    }

    /// Delete: gone for every member immediately, recoverable from Deleted.
    private func removeContent(_ takedown: Takedown) async {
        pendingDeletion = nil
        busyId = takedown.id
        defer { busyId = nil }
        do {
            try await data.softDelete(collection: takedown.collection, id: takedown.id)
            toasts.info("Deleted — gone for everyone, recoverable under Deleted.")
            await load()
            await data.refreshFeed(signedIn: session.isSignedIn)
        } catch {
            toasts.error((error as? LocalizedError)?.errorDescription ?? "Couldn't delete that.")
        }
    }

    private func restoreContent(_ takedown: Takedown) async {
        busyId = takedown.id
        defer { busyId = nil }
        do {
            try await data.restore(collection: takedown.collection, id: takedown.id)
            toasts.success("Restored — still hidden, publish it when you're ready.")
            await load()
            await data.refreshFeed(signedIn: session.isSignedIn)
        } catch {
            toasts.error((error as? LocalizedError)?.errorDescription ?? "Couldn't restore that.")
        }
    }

    /// The only action here that destroys anything. Deleted content only.
    private func purgeContent(_ takedown: Takedown) async {
        pendingPurge = nil
        busyId = takedown.id
        defer { busyId = nil }
        do {
            try await data.purge(collection: takedown.collection, id: takedown.id)
            toasts.info("Purged for good.")
            await load()
            await data.refreshFeed(signedIn: session.isSignedIn)
        } catch {
            toasts.error((error as? LocalizedError)?.errorDescription ?? "Couldn't purge that.")
        }
    }

    private func setReportStatus(_ report: ContentReport, to status: ReportStatus) async {
        busyId = report.id
        defer { busyId = nil }
        do {
            try await data.setReportStatus(id: report.id, status: status)
            toasts.success(status == .reviewed ? "Marked reviewed." : "Reopened.")
            await load()
        } catch {
            toasts.error(
                (error as? LocalizedError)?.errorDescription ?? "Couldn't update that report."
            )
        }
    }

    private func hideReportedContent(_ report: ContentReport) async {
        pendingContentHide = nil
        busyId = report.id
        defer { busyId = nil }
        do {
            try await data.hideReportedContent(report)
            toasts.success("Hidden from everyone and the report marked reviewed.")
            await load()
            await data.refreshFeed(signedIn: session.isSignedIn)
        } catch {
            toasts.error(
                (error as? LocalizedError)?.errorDescription ?? "Couldn't hide that content."
            )
        }
    }

    private func deleteReportedContent(_ report: ContentReport) async {
        pendingContentDeletion = nil
        busyId = report.id
        defer { busyId = nil }
        do {
            try await data.deleteReportedContent(report)
            toasts.success("Content deleted and the report marked reviewed.")
            await load()
            await data.refreshFeed(signedIn: session.isSignedIn)
        } catch {
            toasts.error(
                (error as? LocalizedError)?.errorDescription ?? "Couldn't delete that content."
            )
        }
    }

    private func dismissReport(_ report: ContentReport) async {
        pendingReportDismissal = nil
        busyId = report.id
        defer { busyId = nil }
        do {
            try await data.deleteReport(id: report.id)
            toasts.info("Report dismissed.")
            await load()
        } catch {
            toasts.error(
                (error as? LocalizedError)?.errorDescription ?? "Couldn't dismiss that report."
            )
        }
    }

    private func saveGroup(id: String?, name: String, emails: [String]) async {
        do {
            try await data.saveGroup(id: id, name: name, emails: emails)
            editingGroup = nil
            toasts.success("Group saved.")
            await load()
            await data.loadGroups()
        } catch {
            toasts.error((error as? LocalizedError)?.errorDescription ?? "Couldn't save that group.")
        }
    }

    private func deleteGroup(id: String?) async {
        guard let id else { return }
        do {
            try await data.deleteGroup(id: id)
            editingGroup = nil
            toasts.info("Group deleted.")
            await load()
            await data.loadGroups()
        } catch {
            toasts.error((error as? LocalizedError)?.errorDescription ?? "Couldn't delete that group.")
        }
    }
}

// MARK: - Supporting types

private struct Rejection: Identifiable {
    let collection: String
    let id: String
    let label: String
}

/// A pending publish / hide / delete on one document, held while the
/// confirmation dialog is up.
private struct Takedown: Identifiable {
    let collection: String
    let id: String
    let label: String
    /// Where the content should end up. Always false for a deletion.
    let published: Bool
}

/// Live / Hidden / Deleted / Awaiting approval. Live is the unremarkable case,
/// so it draws nothing.
private struct ContentStatePill: View {
    let state: ContentState

    var body: some View {
        if state == .live {
            EmptyView()
        } else {
            let amber = state == .pending
            Text(state == .pending ? "Pending" : state.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(amber ? Theme.amberInk : Theme.red)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(amber ? Theme.yellow.opacity(0.22) : Theme.red.opacity(0.14))
                .clipShape(Capsule())
        }
    }
}

/// The moderation pair on an event or Lore story. What's offered follows the
/// state: deleted content can only be restored or purged, so a permanent delete
/// is never one tap away from live content.
private struct TakedownButtons: View {
    let state: ContentState
    let isBusy: Bool
    let onTogglePublished: () -> Void
    let onDelete: () -> Void
    let onRestore: () -> Void
    let onPurge: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if state == .deleted {
                capsule("Restore", tint: Theme.ink, action: onRestore)
                dangerCapsule("Purge for good", action: onPurge)
            } else {
                capsule(
                    state == .live ? "Hide from everyone" : "Publish",
                    tint: Theme.ink,
                    action: onTogglePublished
                )
                dangerCapsule("Delete", action: onDelete)
            }
        }
    }

    private func capsule(
        _ title: String, tint: Color, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }

    private func dangerCapsule(
        _ title: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.red)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.surface)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(Theme.red.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }
}

struct GroupDraft: Identifiable {
    let id: String?
    let name: String
    let emails: [String]

    var isNew: Bool { id == nil }
}

// MARK: - Pending card

private struct PendingCard: View {
    let title: String
    let subtitle: String
    let detail: String
    let footnote: String?
    let isBusy: Bool
    var leading: (() -> AnyView)?
    let onApprove: () async -> Void
    let onReject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if let leading { leading() }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }

            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink.opacity(0.85))
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let footnote {
                Text(footnote)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await onApprove() }
                } label: {
                    Text("Approve")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.green)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isBusy)

                Button(action: onReject) {
                    Text("Reject")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Theme.surface)
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(Theme.red.opacity(0.5), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .opacity(isBusy ? 0.6 : 1)
    }
}

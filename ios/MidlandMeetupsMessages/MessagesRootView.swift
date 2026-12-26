import SwiftUI

struct MessagesRootView: View {
    @Environment(SessionStore.self) private var session
    @Environment(InviteModel.self) private var invite
    @Environment(EventBoard.self) private var board
    @Environment(MessagesRouter.self) private var router

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if router.showsInvite {
                    openInvite
                } else {
                    eventList
                }
            }
            .padding(16)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // Pinned, because the button that failed can be far down the list.
        .safeAreaInset(edge: .top, spacing: 0) { errorBanner }
        .background(Theme.bg)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: session.isSignedIn) { _, _ in
            // Signing in can reveal a host's pending event and group events.
            Task {
                if router.showsInvite { await invite.reload() }
                await board.load(session: session)
            }
        }
    }

    @ViewBuilder
    private var errorBanner: some View {
        if !router.errorMessage.isEmpty {
            Text(router.errorMessage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Theme.surface)
        }
    }

    /// A session from before this iMessage app existed stays out of its reach until
    /// the app has run once, so a member can look signed out here.
    @ViewBuilder
    private var signedOutNote: some View {
        if !session.isSignedIn, !session.isRestoring {
            Text("Already use Midland Meetups? Open the app once and you'll be signed in here too.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func navigationButton(
        _ title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.blue)
                .lineLimit(1)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Picking an event

    @ViewBuilder
    private var eventList: some View {
        // Tapping the card in the chat again does nothing while it's still the
        // selected one, so this is the only way back to it.
        if invite.eventId != nil {
            navigationButton(
                invite.event.map { "Back to \($0.title)" } ?? "Back to the invite",
                symbol: "arrow.uturn.backward"
            ) {
                router.showsInvite = true
                router.expand()
            }
        }

        Text("Invite someone")
            .font(Theme.display(20))
            .foregroundStyle(Theme.ink)

        if let error = board.error {
            EmptyNote(error)
            Button("Try again") { Task { await board.load(session: session) } }
                .buttonStyle(SecondaryButtonStyle(tint: Theme.blue))
        } else if !board.hasLoaded {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
        } else if board.events.isEmpty {
            EmptyNote("Nothing coming up yet. New events show up here once they're approved.")
        } else {
            if InviteLink.isConfigured {
                Text("**Send card** lets people with the app RSVP right in Messages. **Send link** works for anyone, including Android and green-bubble chats.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(board.events) { event in
                EventRow(event: event, going: board.goingCounts[event.id] ?? 0, reply: nil) {
                    invite.open(eventId: event.id)
                    router.showsInvite = true
                    router.expand()
                }
            }
        }

        signedOutNote
    }

    // MARK: - One event

    @ViewBuilder
    private var openInvite: some View {
        navigationButton("All events", symbol: "chevron.left") {
            router.showsInvite = false
        }

        switch invite.phase {
        case .idle, .loading:
            ProgressView("Opening the invite…")
                .frame(maxWidth: .infinity, minHeight: 200)
        case .unavailable:
            EmptyNote("This invite isn't live. It's either waiting for an organizer to approve it, or it's been taken down.")
            signedOutNote
        case .failed(let message):
            EmptyNote(message)
            Button("Try again") { Task { await invite.reload() } }
                .buttonStyle(SecondaryButtonStyle(tint: Theme.blue))
        case .loaded(let event):
            if router.isExpanded {
                signedOutNote
                EventInvite(event: event, onJoined: {}) {
                    if event.isSendable {
                        SendButtons(event: event, going: invite.going.count, reply: reply)
                    }
                }
            } else {
                EventRow(event: event, going: invite.going.count, reply: reply, onOpen: router.expand)
            }
        }
    }

    /// "Sam is going", once they've answered.
    private var reply: String? {
        guard let mine = invite.rsvp(for: session.uid) else { return nil }
        let name = session.preferredName.isEmpty ? "A guest" : session.preferredName
        return mine.status == .going ? "\(name) is going" : "\(name) can't make it"
    }
}

private struct EventRow: View {
    let event: MeetupEvent
    let going: Int
    let reply: String?
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onOpen) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        StatusPill(status: event.status)
                        Text(event.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                        MetaRow(
                            symbol: "calendar",
                            text: "\(EventDates.formatShort(event.date)) · \(EventDates.formatTime(event.time))"
                        )
                        if going > 0 {
                            MetaRow(symbol: "person.2", text: "\(going) going")
                        }
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows details and your RSVP")

            if event.isSendable {
                SendButtons(event: event, going: going, reply: reply)
            }
        }
        .cardSurface(padding: 16)
    }
}

private struct SendButtons: View {
    let event: MeetupEvent
    let going: Int
    /// Set once they've RSVPed: the card then carries their answer.
    let reply: String?

    @Environment(EventBoard.self) private var board
    @Environment(MessagesRouter.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Anyone who gets the card can see the event, so say so before it's
            // dropped into the wrong chat.
            if !event.tags.isEmpty {
                MetaRow(symbol: "lock", text: audience)
            }

            HStack(spacing: 10) {
                Button(reply == nil ? "Send card" : "Tell the chat") {
                    router.sendCard(event, going, reply)
                }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityLabel(reply == nil ? "Send card for \(event.title)" : "Tell the chat about \(event.title)")

                // Hidden until the site exists; a dead link is worse than none.
                if InviteLink.isConfigured {
                    Button("Send link") { router.sendLink(event) }
                        .buttonStyle(SecondaryButtonStyle(tint: Theme.blue))
                        .accessibilityLabel("Send link to \(event.title)")
                }
            }
        }
    }

    private var audience: String {
        let names = event.tags.compactMap { board.groupNames[$0] }
        return names.isEmpty ? "Group event" : "Group event: \(names.joined(separator: ", "))"
    }
}

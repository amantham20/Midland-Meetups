import SwiftUI

/// Where an invite link lands when the full app is installed: the event's
/// normal detail screen, in a sheet over whatever tab was showing.
///
/// Fetched by id rather than looked up in the board feed — an invite can point
/// at an event outside the next seven days or outside the viewer's audience
/// groups, and being sent the link is what makes it theirs to see.
struct InviteLandingView: View {
    let eventId: String

    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var invite = InviteModel()

    var body: some View {
        NavigationStack {
            Group {
                switch invite.phase {
                case .idle, .loading:
                    ProgressView("Opening your invite…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.bg)
                case .loaded(let event):
                    EventDetailView(event: event)
                case .unavailable:
                    message(
                        "This invite isn't live yet",
                        "Either the event is still waiting for an organizer to approve it, or it's been taken down. If it's new, try the link again in a little while."
                    )
                case .failed(let text):
                    message("Something went wrong", text)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task(id: session.isSignedIn) {
            // Re-asks after sign-in: a host can read their own pending event.
            if invite.eventId == nil {
                invite.open(eventId: eventId)
            } else {
                await invite.reload()
            }
        }
    }

    private func message(_ title: String, _ body: String) -> some View {
        Screen {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(Theme.display(22))
                    .foregroundStyle(Theme.ink)
                Text(body)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }
}

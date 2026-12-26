import StoreKit
import SwiftUI

struct InviteClipView: View {
    @Environment(SessionStore.self) private var session
    @Environment(InviteModel.self) private var invite

    @State private var showsAppOverlay = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 10) {
                    BrandMark(size: 30)
                    Text("Midland Meetups")
                        .font(Theme.display(17))
                        .foregroundStyle(Theme.ink)
                }

                switch invite.phase {
                case .idle:
                    notice(
                        title: "Open an invite",
                        body: "Tap an invite link someone sent you and the event shows up here."
                    )
                case .loading:
                    ProgressView("Opening your invite…")
                        .frame(maxWidth: .infinity, minHeight: 200)
                case .unavailable:
                    notice(
                        title: "This invite isn't live yet",
                        body: "Either the event is still waiting for an organizer to approve it, or it's been taken down. If it's new, try the link again in a little while."
                    )
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 14) {
                        notice(title: "Something went wrong", body: message)
                        Button("Try again") { Task { await invite.reload() } }
                            .buttonStyle(SecondaryButtonStyle(tint: Theme.blue))
                    }
                case .loaded(let event):
                    EventInvite(event: event) {
                        showsAppOverlay = true
                    } footer: {
                        if let url = InviteLink.url(forEventId: event.id) {
                            ShareLink(item: url, subject: Text("You're invited: \(event.title)")) {
                                Label("Pass it on", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(SecondaryButtonStyle(tint: Theme.blue))
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 120)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.bg)
        .scrollDismissesKeyboard(.interactively)
        // A host's own pending event only becomes readable once they're
        // signed in, so ask again whenever that changes.
        .onChange(of: session.isSignedIn) { _, _ in
            Task { await invite.reload() }
        }
        // Once they're on the list, offer the full app — never before.
        .appStoreOverlay(isPresented: $showsAppOverlay) {
            SKOverlay.AppClipConfiguration(position: .bottom)
        }
    }

    private func notice(title: String, body: String) -> some View {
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

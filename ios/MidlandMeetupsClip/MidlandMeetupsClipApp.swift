import SwiftUI

/// The App Clip: what an iPhone shows when someone taps an invite link in
/// Messages and doesn't have the app. It does one thing — show the event and
/// get the guest on the list — and nothing the full app needs a tab bar for.
@main
struct MidlandMeetupsClipApp: App {
    @State private var session = SessionStore()
    @State private var invite = InviteModel()

    var body: some Scene {
        WindowGroup {
            InviteClipView()
                .environment(session)
                .environment(invite)
                .tint(Theme.blue)
                .task { await session.restore() }
                // The invite link that launched the clip arrives as a web
                // browsing activity. In Xcode, set the `_XCAppClipURL`
                // environment variable on the scheme to simulate one.
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { invite.open(url) }
                }
                .onOpenURL { invite.open($0) }
        }
    }
}

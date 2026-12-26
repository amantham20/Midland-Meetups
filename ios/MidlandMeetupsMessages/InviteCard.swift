import Messages
import SwiftUI

/// Builds the interactive bubble. Its URL is the ordinary invite link, so the
/// event id travels the same way everywhere, and a Mac, which can't run the
/// extension, opens the web page instead.
@MainActor
enum InviteCard {
    static func message(
        for event: MeetupEvent,
        going: Int,
        note: String?,
        session: MSSession
    ) -> MSMessage? {
        guard let url = InviteLink.url(forEventId: event.id) else { return nil }

        let layout = MSMessageTemplateLayout()
        layout.image = banner(for: event)
        layout.caption = event.title
        layout.subcaption = "\(EventDates.formatShort(event.date)) · \(EventDates.formatTime(event.time))"
        layout.trailingCaption = going > 0 ? "\(going) going" : "RSVP"
        layout.trailingSubcaption = note

        let message = MSMessage(session: session)
        message.url = url
        message.layout = layout
        // What the conversation list and older cards collapse to.
        message.summaryText = note.map { "\($0): \(event.title)" } ?? "You're invited: \(event.title)"
        message.accessibilityLabel = [
            "Invite to \(event.title)",
            "\(EventDates.formatLong(event.date)) at \(EventDates.formatTime(event.time))",
            note,
        ].compactMap { $0 }.joined(separator: ". ")
        return message
    }

    private static func banner(for event: MeetupEvent) -> UIImage? {
        let renderer = ImageRenderer(
            content: Banner(event: event).environment(\.colorScheme, .light)
        )
        renderer.scale = 3
        return renderer.uiImage
    }

    /// Fixed colors, not `Theme`: the picture is baked on the sender's phone and
    /// shouldn't depend on whether they happen to be in dark mode.
    private struct Banner: View {
        let event: MeetupEvent

        var body: some View {
            HStack(spacing: 16) {
                BrandMark(size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("YOU'RE INVITED")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(Color(hex: 0x667085))
                    Text(EventDates.formatShort(event.date))
                        .font(Theme.display(22))
                        .foregroundStyle(Color(hex: 0x14181F))
                    Text(event.location)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(hex: 0x667085))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(width: 300, height: 130)
            .background(Color(hex: 0xF5F6F8))
        }
    }
}

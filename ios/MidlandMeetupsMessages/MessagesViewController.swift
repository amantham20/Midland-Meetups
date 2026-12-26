import Messages
import SwiftUI

/// The iMessage app: pick an event, drop an invite in the conversation, and RSVP
/// from the card without leaving Messages.
///
/// Messages owns this controller's lifecycle, so it only relays: conversation
/// events go into the models, and "send this" comes back out as an insert. Nothing
/// is ever sent from here; inserts land in the input field for the person to send.
@objc(MessagesViewController)
final class MessagesViewController: MSMessagesAppViewController {
    private let session = SessionStore()
    private let invite = InviteModel()
    private let board = EventBoard()
    private let router = MessagesRouter()

    override func viewDidLoad() {
        super.viewDidLoad()

        router.sendCard = { [weak self] event, going, note in
            self?.insertCard(event: event, going: going, note: note)
        }
        router.sendLink = { [weak self] event in self?.insertLink(event: event) }
        router.expand = { [weak self] in
            guard let self else { return }
            if presentationStyle == .expanded {
                router.isExpanded = true
            } else {
                requestPresentationStyle(.expanded)
            }
        }

        let root = MessagesRootView()
            .environment(session)
            .environment(invite)
            .environment(board)
            .environment(router)
            .tint(Theme.blue)
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    // MARK: - Conversation lifecycle

    override func willBecomeActive(with conversation: MSConversation) {
        super.willBecomeActive(with: conversation)
        router.errorMessage = ""
        router.isExpanded = presentationStyle == .expanded
        // Every time, not once: they may have signed in or out in the app.
        session.restore()

        if let id = eventId(in: conversation.selectedMessage) {
            invite.open(eventId: id)
            router.showsInvite = true
        }
        Task { await board.load(session: session) }
    }

    override func willTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.willTransition(to: presentationStyle)
        router.isExpanded = presentationStyle == .expanded
    }

    override func didTransition(to presentationStyle: MSMessagesAppPresentationStyle) {
        super.didTransition(to: presentationStyle)
        router.isExpanded = presentationStyle == .expanded
    }

    /// A card tapped while the extension is already on screen.
    override func didSelect(_ message: MSMessage, conversation: MSConversation) {
        super.didSelect(message, conversation: conversation)
        guard let id = eventId(in: message) else { return }
        invite.open(eventId: id)
        router.showsInvite = true
    }

    private func eventId(in message: MSMessage?) -> String? {
        message?.url.flatMap(InviteLink.eventId(from:))
    }

    // MARK: - Inserting

    private func insertCard(event: MeetupEvent, going: Int, note: String?) {
        guard let conversation = activeConversation else { return }
        let selected = conversation.selectedMessage
        // Same session as the card they answered, so the bubble updates in place
        // instead of the thread filling up with copies.
        let messageSession = eventId(in: selected) == event.id ? selected?.session : nil
        guard let message = InviteCard.message(
            for: event, going: going, note: note, session: messageSession ?? MSSession()
        ) else {
            router.errorMessage = "Couldn't make that invite."
            return
        }
        conversation.insert(message) { [weak self] error in
            Task { @MainActor in self?.finishInsert(error) }
        }
    }

    private func insertLink(event: MeetupEvent) {
        guard let conversation = activeConversation,
              let url = InviteLink.url(forEventId: event.id)
        else { return }
        conversation.insertText(url.absoluteString) { [weak self] error in
            Task { @MainActor in self?.finishInsert(error) }
        }
    }

    private func finishInsert(_ error: Error?) {
        if error != nil {
            router.errorMessage = "Couldn't add that to the message. Try again."
        } else {
            router.errorMessage = ""
            // Out of the way of the send button.
            requestPresentationStyle(.compact)
        }
    }
}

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
                    EventInvite(event: event) { showsAppOverlay = true }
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

// MARK: - The invite

private struct EventInvite: View {
    let event: MeetupEvent
    let onJoined: () -> Void

    @Environment(SessionStore.self) private var session
    @Environment(InviteModel.self) private var invite

    private var isPast: Bool { event.date < EventDates.todayISO }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("YOU'RE INVITED")
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.muted)

                StatusPill(status: event.status)

                Text(event.title)
                    .font(Theme.display(30))
                    .tracking(-0.5)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 7) {
                MetaRow(symbol: "calendar", text: EventDates.formatLong(event.date))
                MetaRow(symbol: "clock", text: EventDates.formatTime(event.time))
                MetaRow(symbol: "mappin.and.ellipse", text: event.location)
                MetaRow(symbol: "person", text: "Hosted by \(event.host)")
            }

            if !event.statusNote.isEmpty {
                Text("**Update:** \(event.statusNote)")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMedium, style: .continuous))
            }

            if !event.description.isEmpty {
                Text(event.description)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Group {
                if isPast {
                    Text("This one already happened.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                } else if event.status == .canceled {
                    Text("This event has been canceled.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                } else if session.isRestoring {
                    ProgressView()
                } else if session.isSignedIn {
                    MemberRsvp(onJoined: onJoined)
                } else {
                    QuickJoin(onJoined: onJoined)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()

            if !invite.going.isEmpty {
                Text("**\(invite.going.count) going** — \(invite.going.map(\.name).joined(separator: ", "))")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let url = InviteLink.url(forEventId: event.id) {
                ShareLink(item: url, subject: Text("You're invited: \(event.title)")) {
                    Label("Pass it on", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(SecondaryButtonStyle(tint: Theme.blue))
            }
        }
    }
}

// MARK: - Signed in: two buttons

private struct MemberRsvp: View {
    let onJoined: () -> Void

    @Environment(SessionStore.self) private var session
    @Environment(InviteModel.self) private var invite

    @State private var isSaving = false
    @State private var errorMessage = ""

    private var mine: Rsvp? { invite.rsvp(for: session.uid) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mine?.status == .going ? "You're in!" : "Are you going?")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.ink)

            Text("You'll show up on the list as **\(session.preferredName)**.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                choice("I'm going", .going, Theme.green)
                choice("Can't make it", .notGoing, Theme.muted)
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.red)
            }
        }
    }

    private func choice(_ title: String, _ value: RsvpStatus, _ color: Color) -> some View {
        let isActive = mine?.status == value
        return Button {
            Task { await choose(value) }
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : Theme.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(isActive ? color : Theme.surface)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(isActive ? color : Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(isSaving)
    }

    private func choose(_ value: RsvpStatus) async {
        guard let uid = session.uid else { return }
        // Tapping the active choice clears it, same as everywhere else.
        let next: RsvpStatus? = mine?.status == value ? nil : value
        isSaving = true
        errorMessage = ""
        defer { isSaving = false }
        do {
            try await invite.setRsvp(
                userId: uid,
                name: session.preferredName.isEmpty ? "Guest" : session.preferredName,
                status: next
            )
            if next == .going { onJoined() }
        } catch {
            errorMessage = "Couldn't save that — check your connection and try again."
        }
    }
}

// MARK: - Signed out: one form that signs up *and* RSVPs

private struct QuickJoin: View {
    let onJoined: () -> Void

    @Environment(SessionStore.self) private var session
    @Environment(InviteModel.self) private var invite

    private enum Mode { case register, signIn }
    private enum Field { case name, email, password }

    @State private var mode: Mode = .register
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var isBusy = false
    @State private var errorMessage = ""
    @FocusState private var focus: Field?

    private var canSubmit: Bool {
        !isBusy
            && email.contains("@")
            && password.count >= 6
            && (mode == .signIn || !name.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(mode == .register ? "Count yourself in" : "Sign in to RSVP")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(mode == .register
                     ? "Three fields and you're on the list."
                     : "Welcome back — we'll mark you as going.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
            }

            if mode == .register {
                LabeledField(label: "Your name") {
                    TextField("What should we call you?", text: $name)
                        .textContentType(.name)
                        .submitLabel(.next)
                        .focused($focus, equals: .name)
                        .onSubmit { focus = .email }
                        .fieldBox()
                }
            }

            LabeledField(label: "Email") {
                TextField("you@example.com", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .email)
                    .onSubmit { focus = .password }
                    .fieldBox()
            }

            LabeledField(
                label: mode == .register ? "Choose a password" : "Password",
                hint: mode == .register ? "at least 6 characters" : nil
            ) {
                SecureField("••••••••", text: $password)
                    // `.newPassword` lets iOS offer a strong one and save it,
                    // so most guests never type this field.
                    .textContentType(mode == .register ? .newPassword : .password)
                    .submitLabel(.go)
                    .focused($focus, equals: .password)
                    .onSubmit { if canSubmit { Task { await submit() } } }
                    .fieldBox()
            }

            Button(isBusy ? "One sec…" : mode == .register ? "I'm going" : "Sign in & RSVP") {
                Task { await submit() }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canSubmit)

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                mode = mode == .register ? .signIn : .register
                errorMessage = ""
            } label: {
                Text(mode == .register ? "Already have an account? Sign in" : "New here? Create an account")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.blue)
            }
            .buttonStyle(.plain)

            if mode == .register, !InviteLink.domain.isEmpty {
                Text("By joining you agree to the [Terms](https://\(InviteLink.domain)/terms) and [Privacy Policy](https://\(InviteLink.domain)/privacy).")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func submit() async {
        isBusy = true
        errorMessage = ""
        focus = nil
        defer { isBusy = false }

        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        let trimmedName = name.trimmingCharacters(in: .whitespaces)

        // Step 1: the account. If this throws, nothing else has happened.
        do {
            if mode == .register {
                try await session.register(email: trimmedEmail, password: password, displayName: trimmedName)
            } else {
                try await session.signIn(email: trimmedEmail, password: password)
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "Couldn't sign you up. Check your email and password."
            return
        }
        password = ""

        // Step 2: the RSVP. A failure here leaves them signed in, and the
        // view swaps to the two-button RSVP where they can simply tap again.
        guard let uid = session.uid else { return }
        do {
            try await invite.setRsvp(
                userId: uid,
                name: session.preferredName.isEmpty ? "Guest" : session.preferredName,
                status: .going
            )
            onJoined()
        } catch {
            // Nothing to show: this form is already gone.
        }
    }
}

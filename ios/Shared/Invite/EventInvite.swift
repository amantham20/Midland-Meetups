import SwiftUI

// MARK: - The invite

/// The event, the RSVP (or sign-up) form and who's going. Shared by the App Clip
/// and the iMessage app; `footer` is whatever each one offers next.
struct EventInvite<Footer: View>: View {
    let event: MeetupEvent
    let onJoined: () -> Void
    @ViewBuilder let footer: Footer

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
                if event.status == .canceled {
                    Text("This event has been canceled.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.muted)
                } else if isPast {
                    Text("This one already happened.")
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

            footer
        }
    }
}

// MARK: - Signed in: two buttons

private struct MemberRsvp: View {
    let onJoined: () -> Void

    @Environment(SessionStore.self) private var session
    @Environment(InviteModel.self) private var invite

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
        let isSaving = invite.saving == value
        return Button {
            Task { await choose(value) }
        } label: {
            HStack(spacing: 6) {
                if isActive, !isSaving { Image(systemName: "checkmark") }
                Text(isSaving ? "Saving…" : title)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isActive ? Color.white : Theme.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(isActive ? color : Theme.surface)
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(isActive ? color : Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        // Also while the sign-up form's own RSVP is still saving: a second tap
        // would clear it.
        .disabled(invite.saving != nil)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func choose(_ value: RsvpStatus) async {
        guard let uid = session.uid else { return }
        // Tapping the active choice clears it, same as everywhere else.
        let next: RsvpStatus? = mine?.status == value ? nil : value
        errorMessage = ""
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
                TextField("Email", text: $email, prompt: Text(verbatim: "you@example.com"))
                    // Signing in offers the saved login; signing up, the address
                    // from their contact card.
                    .textContentType(mode == .register ? .emailAddress : .username)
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
        .remembersJoinDraft(name: $name, email: $email, hasAccount: mode == .signIn) { draft in
            if draft.hasAccount { mode = .signIn }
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

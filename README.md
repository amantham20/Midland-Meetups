# Midland Meetups (PWA rewrite)

Progressive Web App rewrite of the Midland Meetups bulletin board.

**Stack:** Next.js (App Router) · React · Tailwind CSS · Firebase Auth · Cloud Firestore · FCM · Next.js Route Handlers (admin claim + reminders) · `@ducanh2912/next-pwa`  
**No Firebase Cloud Functions / Blaze plan required.**

**Removed from the legacy site:** live Chat, Game / Wizards & Waffles / Walter. The old static site is preserved under `_legacy/` for reference.

---

## What ships in this rewrite

| Feature | Implementation |
|--------|----------------|
| Happenings (next 7 days) | Firestore `events` + live `onSnapshot` |
| Event status ticker | Same events feed (`rain-delay` / `canceled` / `relocated`) |
| RSVP + directory | Firestore `rsvps` (one doc per user × event) |
| The Lore Letter | Firestore `memories` + submission form |
| The Squad | Firestore `squad` + inline compressed base64 photos (no Storage) |
| Submit an Event | Auth-gated form (replaces plaintext `SUBMIT_PASSWORD`) |
| Host / author names | Taken from the signed-in account, with a “someone else is hosting” escape hatch |
| Tag a host | Pick a squad member instead of typing a name — they can then edit the event too |
| Edit your own events | Submitter and tagged host edit from `/submit` or the event dialog; admins edit any event from `/admin` → Events |
| Sign-in | Firebase Auth — Email/Password |
| Report content or a user | Firestore `reports` — a Report action on every event and Lore story, plus `/report` (web) and More → Report (iOS) |
| Invite links | `/invite/<eventId>` — one per event, shared from the event, `/submit` or the iOS app. Opens the **App Clip** on an iPhone, the app if it's installed, and this web page on Android/desktop; a guest signs up and RSVPs in one form (§11) |
| iMessage app | Pick an event inside a conversation and send it as a card people RSVP to without leaving Messages, or as an invite link (§11) |
| Admin queue | `/admin` — approve/reject + edit any event end to end, and work the report queue (bootstrap UID and/or admin claim) |
| Hide or delete content | Organizers take an event, Lore story or profile off the board for every member — every takedown writes `approved: false`, so the rules enforce it. Delete is a soft delete: recoverable from Admin → Deleted until purged |
| PWA install | Web App Manifest + service worker via next-pwa |
| Event reminders | FCM tokens + Next.js `/api/cron/reminders` (Vercel Cron or any external cron) |
| Admin claim | Next.js `/api/admin/claim` (optional; bootstrap UIDs already in rules) |

---

## Project layout

```
src/
  app/                 # App Router pages + api/ routes
  components/          # UI
  contexts/            # AuthProvider
  lib/firebase/        # client + admin SDK helpers
  lib/server/          # reminder job logic
  lib/types.ts
  lib/utils.ts
functions/             # DEPRECATED (was Cloud Functions; needs Blaze)
firestore.rules
storage.rules
public/manifest.json
public/firebase-messaging-sw.js
vercel.json            # optional daily cron for reminders
ios/                   # native SwiftUI app (see §10)
_legacy/               # previous HTML/JS/CSS site
```

---

## 1. Create a Firebase project

1. Open [Firebase Console](https://console.firebase.google.com/) → **Add project**.
2. Enable **Authentication** → Sign-in methods:
   - Email/Password
3. Create a **Firestore** database (production mode is fine; rules deploy next).
4. **Storage is optional** — squad photos are compressed base64 on Firestore (no Storage uploads).
5. (Optional but needed for reminders) Enable **Cloud Messaging** and generate a **Web Push certificate** (VAPID key).
6. Project settings → **Your apps** → Web → register app → copy the config object.

## 2. Configure the web app

```bash
cp .env.example .env.local
```

Fill in:

```env
NEXT_PUBLIC_FIREBASE_API_KEY=...
NEXT_PUBLIC_FIREBASE_AUTH_DOMAIN=...
NEXT_PUBLIC_FIREBASE_PROJECT_ID=...
NEXT_PUBLIC_FIREBASE_STORAGE_BUCKET=...
NEXT_PUBLIC_FIREBASE_MESSAGING_SENDER_ID=...
NEXT_PUBLIC_FIREBASE_APP_ID=...
NEXT_PUBLIC_FIREBASE_MEASUREMENT_ID=   # optional
NEXT_PUBLIC_FIREBASE_VAPID_KEY=        # Web Push cert key
NEXT_PUBLIC_ADMIN_UIDS=                # your Firebase Auth UIDs (nav + bootstrap)
```

**Server-only** (for Next.js API routes — not required just to browse/submit):

```env
# Firebase Console → Project settings → Service accounts → Generate new private key
# Paste the whole JSON as a single line string:
FIREBASE_SERVICE_ACCOUNT_JSON={"type":"service_account",...}

# Protects GET/POST /api/cron/reminders
CRON_SECRET=some-long-random-string
```

> Firestore rules treat listed **bootstrap UIDs** and users with the **`admin` custom claim** as admins. Put your UID in both `NEXT_PUBLIC_ADMIN_UIDS` and `firestore.rules` `isBootstrapAdmin()` (already done for the first organizer).

Also paste the same Firebase web config into `public/firebase-messaging-sw.js` for background push.

## 3. Install & run

```bash
npm install
npm run dev
```

Open [http://localhost:3000](http://localhost:3000).

## 4. Deploy Firebase rules & indexes (no Cloud Functions)

```bash
npm install -g firebase-tools
firebase login
firebase use midland-25cd2

firebase deploy --only firestore:rules,firestore:indexes
```

Do **not** run `firebase deploy --only functions` — that needs the Blaze plan. Those jobs live in Next.js instead.

### Grant yourself admin

1. Sign in once and copy your UID (Auth console or `/admin`).
2. Put it in `NEXT_PUBLIC_ADMIN_UIDS` **and** in the `firestore.rules` `isBootstrapAdmin()` list; redeploy rules if you change the rules file. That alone unlocks approve/reject and event status — no service account needed.
3. Optional: add `FIREBASE_SERVICE_ACCOUNT_JSON`, open `/admin` → **Request admin claim** (hits `POST /api/admin/claim`). The button only appears when the server can actually mint claims; without a service account the bootstrap list is the whole story.
4. Approve submissions on `/admin`.

The `/admin` access strip shows which of the two paths is granting you access. It turns yellow only when Firestore actually rejects a read — the usual cause is a UID present in `NEXT_PUBLIC_ADMIN_UIDS` but missing from `isBootstrapAdmin()` in the deployed rules.

You can always flip `approved: true` in the Firestore console.

## 4b. Event reminders (optional)

Route: **`/api/cron/reminders`** (replaces the old scheduled Cloud Function).

1. Set `FIREBASE_SERVICE_ACCOUNT_JSON` and `CRON_SECRET` on the host (e.g. Vercel).
2. Schedule a daily call ~9:00 America/Detroit:
   - **Vercel:** `vercel.json` already has a cron at `0 14 * * *` UTC (≈ 9am EST). Vercel Cron sends the request; set `CRON_SECRET` and either pass it as `Authorization: Bearer …` via a proxy, or use an external cron with the secret.
   - **Any free cron** (cron-job.org, etc.):
     ```bash
     curl -H "Authorization: Bearer $CRON_SECRET" https://your-app.example/api/cron/reminders
     ```

FCM still needs a VAPID key and users who enabled reminders in the app.

## 5. Firestore data model

### `events/{id}`

| Field | Type | Notes |
|-------|------|--------|
| title, host, location, description | string | |
| hostUserId | string | Auth UID of the tagged host; `""` when the name was typed in |
| date | string | `YYYY-MM-DD` |
| time | string | display time |
| status | string | `confirmed` \| `rain-delay` \| `canceled` \| `relocated` |
| statusNote | string | shown with status flags |
| approved | boolean | public only when `true` |
| hidden | boolean | `true` when an organizer took it down (always with `approved: false`) — see below |
| deleted, deletedAt | boolean, timestamp | `true` once an organizer deleted it; the document survives until it's purged |
| createdBy | string | Auth UID — also who may edit the event |
| reminderSent | boolean | set by cron after FCM send; cleared when a host moves the date/time |
| updatedAt | timestamp | stamped on every edit |

`createdBy` and `hostUserId` may edit `title`, `host`, `hostUserId`, `date`,
`time`, `location`, `description`, `status`, `statusNote` and `tags` on their
own event — rules pin every other field, so a host can't self-approve one or
take it over from the account that submitted it. Admins edit anything, on any
event, from **Admin → Events**.

### Hiding, deleting and purging

Every organizer takedown on `events`, `memories` and `squad` works the same way:
**it writes `approved: false`, and that is the thing that removes the content for
everyone.** The public feeds query `approved == true` and the Firestore read rule
enforces the same condition, so a taken-down document isn't merely filtered in
the client — no member, in any audience group, on web or iOS, can read it. The
day-before reminder stops firing for it too.

What differs is only how recoverable it is:

| Action | Writes | Undo |
|--------|--------|------|
| **Hide** | `approved: false`, `hidden: true` | Publish |
| **Delete** | the above plus `deleted: true`, `deletedAt` | Restore (comes back hidden), or Publish |
| **Purge** | removes the document | none — the only destructive step |

Delete is a **soft delete**: nothing leaves the database on the organizer's
click, so a misfire costs a restore rather than the content, and an open report
still has the thing it points at. Purge is offered only on content that is
already deleted, from **Admin → Deleted**, so it can never be the first click.
Rejecting a submission in the review queue is a soft delete too.

`hidden` and `deleted` never gate reads themselves; they only separate "an
organizer pulled this" from "nobody has reviewed this yet", which is what keeps a
takedown out of the review queue instead of looking like a fresh submission.
Nothing queries on them — they drive labels and filters. Members can't write
them: `hostEditableKeysOnly()` leaves them out for events, a memory's author may
only touch `author`, and `takedownMarksUnchanged()` pins them on `squad`.

Two things this does **not** do:

- **The author of a soft-deleted event can still read it.** The events read rule
  admits `createdBy == request.auth.uid`, and narrowing that would break the
  `where("createdBy", ...)` query behind *your events* for anyone with a deleted
  one (Firestore fails a query outright when a single matched document is
  unreadable). Both clients filter `deleted` out of that list instead — it's
  hidden in the UI, not by the rules.
- **RSVPs outlive a purged event.** Rules only let each member delete their own,
  so an admin can't cascade; orphans never render, since the RSVPs page joins
  against approved events.

### `memories/{id}`

`title`, `author`, `date`, `text`, `approved`, `hidden`, `deleted`, `deletedAt`, `createdBy`

### `squad/{id}`

`name`, `occupation`, `age`, `gender`, `socialLink`, `bio`, `photoBase64`, `photoMimeType`, `photoUrl` (legacy/empty), `approved`, `hidden`, `deleted`, `deletedAt`, `createdBy`

Photos are **not** in Cloud Storage. The browser compresses to ~320px JPEG and stores base64 on the document. Client caches (memory + `sessionStorage` + Firestore persistent cache) avoid rebuilding/re-fetching on every visit.

### `rsvps/{userId}_{eventId}`

`eventId`, `userId`, `name`, `status` (`going` \| `not-going`), `updatedAt`

`name` is always the account's own name — there's no alias to pick when you RSVP.

### `reports/{id}`

| Field | Type | Notes |
|-------|------|--------|
| targetType | string | `event` \| `memory` \| `member` \| `other` (`other` = the general form) |
| targetId | string | document id of the reported content; `""` for a general report |
| targetLabel | string | title/name captured when filed, so the queue still reads after a delete |
| reason | string | `harassment`, `hate`, `sexual`, `violence`, `spam`, `impersonation`, `illegal`, `other` |
| details | string | free text, capped at 2,000 characters by the rules |
| reportedBy | string | Auth UID, pinned to `request.auth.uid` by the rules |
| reporterEmail, reporterName | string | so an organizer can follow up |
| status | string | `open` \| `reviewed` — creates are pinned to `open` |
| createdAt | timestamp | |

Write-only for members: reporting needs an account so the collection isn't an
open write endpoint, and **only admins can read** — a reporter can't read back
even their own report. Admins mark a report reviewed, hide or delete what it
points at, or dismiss it. Both hiding and deleting take the content off the
board for everyone while leaving the evidence in place — deleting is soft. The
published fallback is the address in the Terms.

### `fcmTokens/{token}`

`token`, `userId`, `updatedAt`

**Not present:** `chat`, `scores`, `walterProgress` — intentionally dropped.

## 6. PWA

- Manifest: `public/manifest.json`
- Service worker generated by `@ducanh2912/next-pwa` on **production** builds (`npm run build`)
- Offline document fallback: `/offline`
- Install from mobile browser “Add to Home Screen” after deploy over HTTPS

## 7. Hosting the Next.js app

GitHub Pages is static-only and is **not** a good fit for this Next.js app anymore.

Recommended:

- **Firebase App Hosting** or **Cloud Run / Hosting + SSR**
- **Vercel** (drop-in for Next.js)
- Any Node host that runs `next start`

```bash
npm run build
npm start
```

Point the host env vars at the same `.env` values.

## 8. Migration from Google Sheets

The Apps Script / Sheet stack in `_legacy/` is no longer used by the app.

A spreadsheet export and import script live under **`conversions/`**:

```bash
python3 conversions/import_to_firestore.py --dry-run
python3 conversions/import_to_firestore.py   # needs FIREBASE_SERVICE_ACCOUNT_JSON
```

See [`conversions/README.md`](conversions/README.md). New RSVPs still need real Firebase accounts; imported legacy RSVPs use synthetic `legacy_*` user ids.

## 9. Local development without Firebase

If env keys are missing, pages show a **Connect Firebase** notice instead of crashing.

---

## 10. Native iOS app

`ios/` is a native SwiftUI app for the same Firestore project — not a web view. It
shares no code with the Next.js app; the domain types, audience rules, and date
helpers are ported to Swift, and the design tokens from `globals.css` are ported to
`ios/Shared/Design/Theme.swift`.

The project has three targets: **MidlandMeetups** (the app), **MidlandMeetupsClip**
(the App Clip that invite links open) and **MidlandMeetupsMessages** (the iMessage
app) — see §11 for the last two. `ios/Shared/` is compiled into all three —
networking, models, session, theme, the invite and RSVP views; `ios/MidlandMeetups/`,
`ios/MidlandMeetupsClip/` and `ios/MidlandMeetupsMessages/` are each target's own
screens. Keep `Shared/` lean: everything in it counts against the App Clip's size
limit.

**Why REST instead of the Firebase iOS SDK.** That SDK needs a
`GoogleService-Info.plist` from an *iOS* app registered in the Firebase console;
this project only has web credentials. Firebase's REST APIs accept exactly those —
the web API key for signed-out reads, a Firebase ID token for everything else — and
Firestore evaluates the same `firestore.rules` either way. No third-party
dependencies, no CocoaPods, no SwiftPM.

### Build & run

```bash
./ios/Scripts/generate-firebase-config.sh
```

That reads `.env.local` (it finds the main checkout automatically when you're in a
git worktree) and writes `ios/Shared/Config/Firebase.plist`, which is
gitignored just like `.env.local`. Without it the app shows the same **Connect
Firebase** notice the web app does. Then open `ios/MidlandMeetups.xcodeproj` and run,
or from the command line:

```bash
xcodebuild -project ios/MidlandMeetups.xcodeproj -scheme MidlandMeetups -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

### What's there

| Web page | iOS |
|----------|-----|
| `/` Happenings | Happenings tab — next 7 days, status ticker, event detail with RSVP and (for the host) Edit |
| `/rsvps` | RSVPs tab — upcoming / past, going and can't-make-it lists |
| `/lore` | Lore tab — archive + submit a memory |
| `/squad` | Squad tab — member grid, join/edit your profile with a photo picker |
| `/submit` | More → Submit an Event, your own submissions with Edit, and the **+** on Happenings |
| `/login` | More → Sign in (Identity Toolkit REST; session in the keychain) |
| `/admin` | More → Admin queue — approvals, full edit on any event, hide/delete on events and Lore stories, audience groups, reports |
| `/report` | More → Report content or a user, plus a Report action on every event and Lore story |
| Game link | More → Game (opens in the browser) |

Native additions: **Add to Calendar** writes straight into the user's calendar via
EventKit (write-only permission — it never reads existing events), dark mode, and
pull-to-refresh.

### Differences from the web app

- **No realtime.** Firestore's live channel is gRPC-only, so `onSnapshot` becomes a
  refresh on appear, on pull-to-refresh, on foreground, and immediately after the
  app's own writes.
- **No push notifications.** The web build's FCM/`fcmTokens` flow would need an APNs
  key and an iOS app registered in Firebase; the daily reminder cron still runs
  server-side and emails/pushes on the web as before.
- **Admin email → uid linking is web-only.** That path calls a `firebase-admin`
  Next.js route, and the app has no server. Squad ownership in `firestore.rules` is
  matched by email, so admin editing works regardless.

---

## 11. Invite links, the App Clip & iMessage

Every event has one invite link: `https://<your-site>/invite/<eventId>`. The
**Invite people** button (event dialog, `/submit`, and the iOS event screen) puts
it in the share sheet. What happens when someone taps it in a message:

| Their device | What opens |
|---|---|
| iPhone, app not installed | The **App Clip** — a card slides up over Messages/Safari with the event and a three-field "I'm going" form. No App Store trip. |
| iPhone, app installed | The app, straight to that event (universal link). |
| Android, desktop, anything else | The `/invite/<eventId>` web page, with the same form. Nothing to configure — it's just a URL. |

There is **one** App Clip, not one per event — Apple ships an App Clip as part of
the app, and it reads the event id out of whichever link launched it. So creating
an event needs no extra step: the link exists the moment the event does.

**Approval still applies.** A link to an event that hasn't been approved shows
"This invite isn't live yet" to everyone except its host, and starts working the
moment an organizer approves it. An invite link is also the one way to see an
audience-tagged event without being in the group — being sent the link is the
invitation.

### What the RSVP form remembers

- **Sign-in:** once someone has joined, later invites are one tap.
- **Name and email:** saved on the device as they're typed, on iOS and the web, and
  kept after signing out. Deleting the account in the iOS app clears them there.
- **Password:** never saved by us. iOS and the browser offer to save and fill it. The
  `webcredentials` entries in the association file and entitlements let one saved
  password work on the site, in the app and in the App Clip.

### Sending invites from iMessage

The app brings an iMessage app with it. In any conversation, tap **+** →
**Midland Meetups**, pick an event, and send it one of two ways:

| Button | What it sends | Who it's for |
|---|---|---|
| **Send card** | An interactive card. Tapping it opens the event inside Messages, with the RSVP buttons. | People who have the app. On an iPhone without it, tapping offers the App Store; a Mac opens the web page; a green-bubble chat gets a picture and the link. |
| **Send link** | The ordinary invite link. | Everyone: the App Clip on an iPhone, the web page on Android and desktop. |

Once someone has RSVPed from a card, **Tell the chat** puts an updated card ("Sam is
going") in the input field. The RSVP itself is saved either way. Nothing is ever sent
until the person presses send.

An RCS or SMS chat, which includes any group with one Android member, can't show
interactive cards to anyone in it. Use **Send link** there.

The list holds every upcoming event that person can see, under the same audience
rules as Happenings. **Send link** stays hidden until `INVITE_DOMAIN` is set, because
the link would go nowhere.

The app and the iMessage app share one sign-in, through the keychain access group
`com.midlandmeetups.shared` in both entitlements files. A session from before the
iMessage app existed moves into that group the first time the updated app is opened,
so until then a member looks signed out in Messages.

### One-time setup

None of this works until the site and the app are told about each other.

1. **Set the domain.** In Xcode: project → Build Settings → `INVITE_DOMAIN` →
   your production host, no scheme (e.g. `meetups.example.com`). It's defined once
   at the project level and feeds the associated domains and every link the app, the
   clip and the iMessage app share. It is set to `midland-meetups.vercel.app`; change it if the site moves.
2. **Deploy the web app** to that domain. Check that
   `https://<domain>/.well-known/apple-app-site-association` returns JSON listing
   `6X7Z8YT87M.com.midlandmeetups.app.Clip`. (If you fork under another team or
   bundle id, set `APPLE_TEAM_ID` / `IOS_BUNDLE_ID` on the host.)
3. **Register the App Clip and the iMessage app.** Opening the project with
   automatic signing creates the `com.midlandmeetups.app.Clip` and
   `com.midlandmeetups.app.Messages` identifiers and enables Associated Domains
   where it's needed. Archive the **MidlandMeetups** scheme — both are embedded in
   it — and upload.
4. **App Store Connect** → your app version → **App Clip**: add the header image
   (1800×1200), subtitle and action ("Open"). That's the *default App Clip
   experience*, and it's what Messages and Safari show for invite links. An
   advanced experience is only needed for QR/NFC codes.
5. **After the app is live**, set `NEXT_PUBLIC_IOS_APP_STORE_ID` (the numeric id
   from the App Store URL) on the web host. The invite page's
   `apple-itunes-app` tag then names the app as well as the clip.

App Clips only launch from links once the app version containing them is
**approved and released** (or via TestFlight's App Clip invocation list). Until
then every iPhone gets the web page, which works on its own.

### Testing without shipping

- **Simulator / device from Xcode:** run the **MidlandMeetupsClip** scheme. Its
  `_XCAppClipURL` environment variable (Edit Scheme → Run → Arguments) is the
  link it pretends to have been opened with — put a real event id in it.
- **On a device:** Settings → Developer → Local Experiences → register your
  invite URL prefix with the clip's bundle id, then open a link from Messages.
- **Web:** just open `/invite/<eventId>` in a phone-sized browser window.

A guest who signs up in the clip and later installs the app should stay signed
in: the session lives in the keychain under a service name both targets share,
and iOS (15.4+) hands an App Clip's keychain items to its app on install. That
hand-off can only be exercised with a TestFlight or App Store build, so confirm
it there.

---

## Scripts

| Command | Purpose |
|---------|---------|
| `npm run dev` | Next dev server |
| `npm run build` | Production build (+ PWA assets) |
| `npm start` | Serve production build |
| `npm run lint` | ESLint |

---

## Design tokens

Ported from the legacy `style.css` into Tailwind theme tokens in `src/app/globals.css`:

`--bg`, `--surface`, `--ink`, `--muted`, `--blue`, `--red`, `--yellow`, `--green`, Space Grotesk / Inter / JetBrains Mono.

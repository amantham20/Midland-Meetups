"use client";

import { useEffect, useMemo, useState, type FormEvent } from "react";
import Link from "next/link";
import { ConfigNotice } from "@/components/ConfigNotice";
import { Icons } from "@/components/Icons";
import { ShareInviteButton } from "@/components/ShareInviteButton";
import { StatusPill } from "@/components/StatusPill";
import { useAuth } from "@/contexts/AuthContext";
import { useToast } from "@/contexts/ToastContext";
import { registerWithEmail, signInWithEmail } from "@/lib/firebase/auth";
import {
  setRsvp,
  subscribeEvent,
  subscribeEventRsvps,
} from "@/lib/firebase/data";
import { saveJoinDraft, useJoinDraft } from "@/lib/joinDraft";
import type { MeetupEvent, Rsvp, RsvpStatus } from "@/lib/types";
import {
  accountDisplayName,
  buildGoogleCalendarUrl,
  formatDateLong,
  formatTimeDisplay,
  todayIso,
} from "@/lib/utils";

/**
 * Where an invite link lands in a browser — Android, desktop, or an iPhone
 * that skipped the App Clip. Shows the one event and gets a newcomer from
 * "who sent me this?" to "I'm going" in a single form.
 */
export function InviteClient({
  eventId,
  initialEvent,
}: {
  eventId: string;
  /** Server-fetched copy, present only when the event is public (approved). */
  initialEvent: MeetupEvent | null;
}) {
  const { user, loading: authLoading, configured } = useAuth();
  const [event, setEvent] = useState<MeetupEvent | null>(initialEvent);
  // "unknown" until the live read settles one way or the other.
  const [availability, setAvailability] = useState<
    "unknown" | "offline" | "ok" | "unavailable"
  >(initialEvent ? "ok" : "unknown");
  const [rsvps, setRsvps] = useState<Rsvp[]>([]);

  // Re-subscribes on sign-in: a host can read their own pending event, a
  // stranger can't, so the answer depends on who is asking.
  useEffect(() => {
    if (!configured || authLoading) return;
    return subscribeEvent(
      eventId,
      (data) => {
        setEvent(data);
        setAvailability(data ? "ok" : "unavailable");
      },
      () => {
        setEvent(null);
        setAvailability("unavailable");
      },
      // Keep showing whatever we already have, such as the server's copy.
      () => setAvailability((now) => (now === "unknown" ? "offline" : now)),
    );
  }, [eventId, configured, authLoading, user?.uid]);

  useEffect(() => {
    if (!configured) return;
    return subscribeEventRsvps(eventId, setRsvps, (err) => console.error(err));
  }, [eventId, configured]);

  if (!configured) return <ConfigNotice />;

  if (!event) {
    return availability === "unknown" ? (
      <p className="text-muted">Opening your invite…</p>
    ) : availability === "offline" ? (
      <p className="text-muted">
        Couldn&apos;t open the invite. Check your connection. It opens by itself
        once you&apos;re back online.
      </p>
    ) : (
      <div className="form-card max-w-xl">
        <h1 className="font-display text-2xl font-bold text-ink">
          This invite isn&apos;t live yet
        </h1>
        <p className="mt-3 text-muted">
          Either the event is still waiting for an organizer to approve it, or
          it&apos;s been taken down. If it&apos;s new, try the link again in a
          little while.
        </p>
        <div className="mt-5 flex flex-wrap gap-3">
          <Link href="/" className="btn-primary">
            See what&apos;s happening
          </Link>
          {!user && (
            <Link
              href={`/login?next=${encodeURIComponent(`/invite/${eventId}`)}`}
              className="btn btn-secondary"
            >
              It&apos;s my event — sign in
            </Link>
          )}
        </div>
      </div>
    );
  }

  return <Invite event={event} rsvps={rsvps} />;
}

function Invite({ event, rsvps }: { event: MeetupEvent; rsvps: Rsvp[] }) {
  const { user } = useAuth();
  const going = useMemo(
    () => rsvps.filter((r) => r.status === "going"),
    [rsvps],
  );
  const isPast = event.date < todayIso();
  const isCanceled = event.status === "canceled";

  return (
    <div className="mx-auto max-w-xl">
      <div className="mb-2 text-xs font-semibold uppercase tracking-[0.12em] text-muted">
        You&apos;re invited
      </div>
      <div className="mb-3 flex flex-wrap items-center gap-2">
        <StatusPill status={event.status} />
        {!event.approved && (
          <span className="badge badge-amber">Awaiting approval</span>
        )}
      </div>
      <h1 className="font-display text-[clamp(1.9rem,5vw,2.6rem)] font-bold leading-tight tracking-tight text-ink">
        {event.title}
      </h1>

      <div className="mt-5 space-y-2 text-[0.98rem] text-muted [&_svg]:shrink-0">
        <div className="flex items-center gap-2">
          {Icons.calendar} {formatDateLong(event.date)}
        </div>
        <div className="flex items-center gap-2">
          {Icons.clock} {formatTimeDisplay(event.time)}
        </div>
        <div className="flex items-center gap-2">
          {Icons.pin} {event.location}
        </div>
        <div>Hosted by {event.host}</div>
      </div>

      {event.statusNote && (
        <p className="mt-4 rounded-md bg-surface-2 px-3 py-2 text-sm text-ink">
          <strong>Update:</strong> {event.statusNote}
        </p>
      )}

      {event.description && (
        <p className="mt-5 whitespace-pre-wrap text-[0.98rem] leading-relaxed text-ink">
          {event.description}
        </p>
      )}

      {!event.approved && (
        <p className="mt-5 rounded-md bg-surface-2 px-3 py-2 text-sm text-ink">
          Only you can see this until an organizer approves it. You can send
          the link now — it starts working for everyone else the moment the
          event is approved.
        </p>
      )}

      <div className="mt-7 rounded-lg border border-border bg-surface-2/50 p-5">
        {isCanceled ? (
          <p className="text-sm text-muted">This event has been canceled.</p>
        ) : isPast ? (
          <p className="text-sm text-muted">
            This one already happened.{" "}
            <Link href="/" className="font-semibold text-blue hover:underline">
              See what&apos;s coming up
            </Link>
            .
          </p>
        ) : user ? (
          <MemberRsvp event={event} rsvps={rsvps} />
        ) : (
          <QuickJoin event={event} />
        )}
      </div>

      {going.length > 0 && (
        <p className="mt-4 text-sm text-muted">
          <strong className="font-semibold text-ink">
            {going.length} going
          </strong>{" "}
          — {going.map((r) => r.name).join(", ")}
        </p>
      )}

      <div className="mt-6 flex flex-wrap items-center gap-4">
        <ShareInviteButton event={event} label="Pass it on" />
        <Link href="/" className="text-sm font-semibold text-blue hover:text-blue-ink">
          See everything on the board
        </Link>
      </div>
    </div>
  );
}

/** Already signed in: the same two-button RSVP as the event dialog. */
function MemberRsvp({ event, rsvps }: { event: MeetupEvent; rsvps: Rsvp[] }) {
  const { user } = useAuth();
  const toast = useToast();
  const [saving, setSaving] = useState(false);
  const mine = user ? rsvps.find((r) => r.userId === user.uid) : undefined;
  const myName = accountDisplayName(user) || user?.email || "Guest";

  async function choose(value: RsvpStatus) {
    if (!user) return;
    const next = mine?.status === value ? null : value;
    setSaving(true);
    try {
      await setRsvp({
        eventId: event.id,
        userId: user.uid,
        name: myName,
        status: next,
      });
      toast.success(
        next === "going"
          ? "You're going!"
          : next
            ? "Marked as not going."
            : "RSVP cleared.",
      );
    } catch (err) {
      console.error(err);
      toast.error("Couldn't save that — check your connection and try again.");
    } finally {
      setSaving(false);
    }
  }

  return (
    <>
      <div className="mb-1 text-sm font-semibold text-ink">
        {mine?.status === "going" ? "You're in!" : "Are you going?"}
      </div>
      <p className="mb-3 text-sm text-muted">
        You&apos;ll show up on the list as{" "}
        <strong className="font-semibold text-ink">{myName}</strong>.
      </p>
      <div className="flex flex-wrap gap-2">
        <button
          type="button"
          disabled={saving}
          onClick={() => void choose("going")}
          className={`rounded-full px-4 py-2 text-sm font-semibold transition ${
            mine?.status === "going"
              ? "bg-green text-white"
              : "border border-border bg-surface text-ink hover:bg-surface-2"
          }`}
        >
          I&apos;m going
        </button>
        <button
          type="button"
          disabled={saving}
          onClick={() => void choose("not-going")}
          className={`rounded-full px-4 py-2 text-sm font-semibold transition ${
            mine?.status === "not-going"
              ? "bg-muted text-white"
              : "border border-border bg-surface text-ink hover:bg-surface-2"
          }`}
        >
          Can&apos;t make it
        </button>
      </div>
      {mine?.status === "going" && (
        <a
          href={buildGoogleCalendarUrl(event)}
          target="_blank"
          rel="noopener noreferrer"
          className="mt-4 inline-flex text-sm font-semibold text-blue hover:text-blue-ink"
        >
          Add to Google Calendar
        </a>
      )}
    </>
  );
}

/**
 * Signed out: one form that creates the account *and* RSVPs, so a first-time
 * guest never has to find the sign-in page and come back.
 */
function QuickJoin({ event }: { event: MeetupEvent }) {
  const toast = useToast();
  const draft = useJoinDraft();
  const [chosenMode, setMode] = useState<"register" | "signin" | null>(null);
  const mode = chosenMode ?? (draft.hasAccount ? "signin" : "register");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  async function onSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const fd = new FormData(e.currentTarget);
    const email = String(fd.get("email") || "").trim();
    const password = String(fd.get("password") || "");
    const name = String(fd.get("name") || "").trim();

    setBusy(true);
    setError("");
    // Saving the draft below would otherwise flip a new sign-up to "sign in".
    setMode(mode);
    try {
      const account =
        mode === "register"
          ? await registerWithEmail(email, password, name)
          : await signInWithEmail(email, password);
      saveJoinDraft({ email, ...(name && { name }), hasAccount: true });
      await setRsvp({
        eventId: event.id,
        userId: account.uid,
        name:
          name || accountDisplayName(account) || account.email || "Guest",
        status: "going",
      });
      toast.success("You're going!");
      // No navigation: the auth listener swaps this form for the RSVP buttons.
    } catch (err) {
      console.error(err);
      const code = (err as { code?: string })?.code || "";
      let msg: string;
      if (code === "auth/email-already-in-use") {
        msg = "That email already has an account — sign in instead.";
        setMode("signin");
      } else if (mode === "register") {
        msg =
          "Couldn't sign you up. Use a valid email and a password of at least 6 characters.";
      } else {
        msg = "Couldn't sign in. Check your email and password.";
      }
      setError(msg);
      toast.error(msg);
    } finally {
      setBusy(false);
    }
  }

  return (
    <form
      onSubmit={(e) => void onSubmit(e)}
      onChange={(e) => {
        const fd = new FormData(e.currentTarget);
        const name = fd.get("name");
        saveJoinDraft({
          email: String(fd.get("email") || ""),
          ...(name !== null && { name: String(name) }),
        });
      }}
    >
      <div className="mb-1 text-sm font-semibold text-ink">
        {mode === "register" ? "Count yourself in" : "Sign in to RSVP"}
      </div>
      <p className="mb-4 text-sm text-muted">
        {mode === "register"
          ? "Three fields and you're on the list."
          : "Welcome back — we'll mark you as going."}
      </p>

      {mode === "register" && (
        <div className="form-row">
          <label className="field-label" htmlFor="invite-name">
            Your name
          </label>
          <input
            className="field"
            id="invite-name"
            name="name"
            required
            autoComplete="name"
            defaultValue={draft.name}
            placeholder="What should we call you?"
          />
        </div>
      )}
      <div className="form-row">
        <label className="field-label" htmlFor="invite-email">
          Email
        </label>
        <input
          className="field"
          id="invite-email"
          name="email"
          type="email"
          required
          autoComplete={mode === "register" ? "email" : "username"}
          defaultValue={draft.email}
        />
      </div>
      <div className="form-row">
        <label className="field-label" htmlFor="invite-password">
          {mode === "register" ? "Choose a password" : "Password"}
        </label>
        <input
          className="field"
          id="invite-password"
          name="password"
          type="password"
          required
          minLength={6}
          autoComplete={mode === "register" ? "new-password" : "current-password"}
        />
      </div>

      <button type="submit" className="btn-primary w-full" disabled={busy}>
        {busy ? "One sec…" : mode === "register" ? "I'm going" : "Sign in & RSVP"}
      </button>

      {error && <p className="mt-3 text-sm text-red">{error}</p>}

      <p className="mt-4 text-sm text-muted">
        {mode === "register" ? "Already have an account? " : "New here? "}
        <button
          type="button"
          className="font-semibold text-blue"
          onClick={() => {
            setMode(mode === "register" ? "signin" : "register");
            setError("");
          }}
        >
          {mode === "register" ? "Sign in" : "Create an account"}
        </button>
      </p>
      {mode === "register" && (
        <p className="mt-2 text-xs text-muted">
          By joining you agree to the{" "}
          <Link href="/terms" className="underline">
            Terms
          </Link>{" "}
          and{" "}
          <Link href="/privacy" className="underline">
            Privacy Policy
          </Link>
          .
        </p>
      )}
    </form>
  );
}

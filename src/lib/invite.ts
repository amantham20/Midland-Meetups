import type { EventStatus, MeetupEvent } from "./types";

/**
 * Invite links.
 *
 * Every event has exactly one: `https://<site>/invite/<eventId>`. The same URL
 * does three jobs depending on who opens it —
 *
 *  - iPhone without the app: iOS shows the App Clip card (see the
 *    `apple-itunes-app` meta tag on the invite page and
 *    `/.well-known/apple-app-site-association`), and the clip signs them up.
 *  - iPhone with the app: it's a universal link, so the app opens the event.
 *  - Android / desktop: there's nothing to intercept it, so it's just this web
 *    page, which carries the same quick sign-up.
 */
export function invitePath(eventId: string): string {
  return `/invite/${encodeURIComponent(eventId)}`;
}

export function inviteUrl(eventId: string, origin: string): string {
  return `${origin.replace(/\/+$/, "")}${invitePath(eventId)}`;
}

/** What gets pasted into a message alongside the link. */
export function inviteMessage(event: Pick<MeetupEvent, "title">): string {
  return `You're invited: ${event.title}`;
}

// Apple identifiers. Defaults match ios/MidlandMeetups.xcodeproj; the env
// overrides exist so a fork doesn't have to edit source.
const TEAM_ID = process.env.APPLE_TEAM_ID || "6X7Z8YT87M";
const APP_BUNDLE_ID = process.env.IOS_BUNDLE_ID || "com.midlandmeetups.app";

export const IOS_APP = {
  appId: `${TEAM_ID}.${APP_BUNDLE_ID}`,
  clipBundleId: `${APP_BUNDLE_ID}.Clip`,
  clipAppId: `${TEAM_ID}.${APP_BUNDLE_ID}.Clip`,
  /** Numeric App Store id — only known once the app is live. */
  appStoreId: (process.env.NEXT_PUBLIC_IOS_APP_STORE_ID || "").trim(),
};

/**
 * Content for `<meta name="apple-itunes-app">`. This tag is what makes Safari
 * and Messages offer the App Clip for an invite link.
 */
export function appClipMetaContent(): string {
  const parts = [
    IOS_APP.appStoreId ? `app-id=${IOS_APP.appStoreId}` : "",
    `app-clip-bundle-id=${IOS_APP.clipBundleId}`,
    "app-clip-display=card",
  ];
  return parts.filter(Boolean).join(", ");
}

type RestValue = {
  stringValue?: string;
  booleanValue?: boolean;
  arrayValue?: { values?: RestValue[] };
};

/**
 * Server-side read of one event over Firestore REST with the public web API
 * key — i.e. as a signed-out visitor, so the security rules decide. Returns
 * null for anything a stranger couldn't see (missing, or not approved yet).
 *
 * Used for the invite page's link preview; no service account needed.
 */
export async function fetchPublicEvent(id: string): Promise<MeetupEvent | null> {
  const projectId = process.env.NEXT_PUBLIC_FIREBASE_PROJECT_ID;
  const apiKey = process.env.NEXT_PUBLIC_FIREBASE_API_KEY;
  if (!projectId || !apiKey || !/^[\w-]{1,128}$/.test(id)) return null;

  const url =
    `https://firestore.googleapis.com/v1/projects/${projectId}` +
    `/databases/(default)/documents/events/${id}?key=${apiKey}`;
  try {
    const res = await fetch(url, { cache: "no-store" });
    if (!res.ok) return null;
    const json = (await res.json()) as { fields?: Record<string, RestValue> };
    const f = json.fields || {};
    const str = (k: string) => f[k]?.stringValue ?? "";
    if (f.approved?.booleanValue !== true) return null;
    return {
      id,
      title: str("title"),
      host: str("host"),
      hostUserId: str("hostUserId") || undefined,
      date: str("date"),
      time: str("time"),
      location: str("location"),
      description: str("description"),
      status: (str("status") as EventStatus) || "confirmed",
      statusNote: str("statusNote"),
      approved: true,
      tags: (f.tags?.arrayValue?.values || [])
        .map((v) => v.stringValue || "")
        .filter(Boolean),
      createdBy: str("createdBy") || undefined,
    };
  } catch {
    return null;
  }
}

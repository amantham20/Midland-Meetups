import type { Metadata } from "next";
import { appClipMetaContent, fetchPublicEvent } from "@/lib/invite";
import { formatDateLong, formatTimeDisplay } from "@/lib/utils";
import { InviteClient } from "./InviteClient";

export const dynamic = "force-dynamic";

type Props = { params: Promise<{ id: string }> };

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { id } = await params;
  const event = await fetchPublicEvent(id);

  const title = event ? `You're invited: ${event.title}` : "You're invited";
  const description = event
    ? [
        formatDateLong(event.date),
        formatTimeDisplay(event.time),
        event.location,
        event.host ? `Hosted by ${event.host}` : "",
      ]
        .filter(Boolean)
        .join(" · ")
    : "Open the invite to see the details and say you're in.";

  return {
    title,
    description,
    openGraph: { title, description, type: "website", siteName: "Midland Meetups" },
    // Invite links are for the people they were sent to.
    robots: { index: false, follow: false },
    // Offers the App Clip in Safari and Messages on iOS. Everywhere else the
    // tag is ignored and this page is the whole experience.
    other: { "apple-itunes-app": appClipMetaContent() },
  };
}

export default async function InvitePage({ params }: Props) {
  const { id } = await params;
  const event = await fetchPublicEvent(id);
  return <InviteClient eventId={id} initialEvent={event} />;
}

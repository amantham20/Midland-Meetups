"use client";

import { Icons } from "./Icons";
import { toast } from "@/lib/toast-store";
import { inviteMessage, inviteUrl } from "@/lib/invite";

/**
 * Hands an event's invite link to the system share sheet (Messages, WhatsApp,
 * …) where there is one, and copies it to the clipboard everywhere else.
 */
export function ShareInviteButton({
  event,
  label = "Invite people",
  className = "btn btn-secondary btn-sm",
}: {
  event: { id: string; title: string };
  label?: string;
  className?: string;
}) {
  async function onShare() {
    const url = inviteUrl(event.id, window.location.origin);
    if (typeof navigator.share === "function") {
      try {
        // Just the title and URL: Messages turns a bare link into the rich
        // invite card, and extra body text would crowd it out.
        await navigator.share({ title: inviteMessage(event), url });
        return;
      } catch (err) {
        // Closing the sheet is not an error worth reporting.
        if (err instanceof DOMException && err.name === "AbortError") return;
      }
    }
    try {
      await navigator.clipboard.writeText(url);
      toast.success("Invite link copied — paste it into a message.");
    } catch {
      toast.info(url);
    }
  }

  return (
    <button type="button" className={className} onClick={() => void onShare()}>
      {Icons.link}
      {label}
    </button>
  );
}

import { useSyncExternalStore } from "react";

/**
 * What someone last typed into a sign-up or sign-in form on this device, so a
 * reload or a second invite doesn't start from blank. Never the password; the
 * browser's password manager handles that.
 */
export interface JoinDraft {
  name: string;
  email: string;
  /** They have an account, so open the invite form on "sign in". */
  hasAccount: boolean;
}

const KEY = "mm-join-draft";

// Storage throws when the browser blocks it; forgetting is fine then.
function read(): string | null {
  try {
    return localStorage.getItem(KEY);
  } catch {
    return null;
  }
}

function parse(raw: string | null): JoinDraft {
  let saved: Partial<JoinDraft> | null = null;
  try {
    saved = raw ? JSON.parse(raw) : null;
  } catch {
    // Unreadable: same as nothing saved.
  }
  return {
    name: String(saved?.name || ""),
    email: String(saved?.email || ""),
    hasAccount: saved?.hasAccount === true,
  };
}

/** Keeps the saved name when a sign-in form, which has no name field, saves. */
export function saveJoinDraft(changes: Partial<JoinDraft>): void {
  try {
    localStorage.setItem(KEY, JSON.stringify({ ...parse(read()), ...changes }));
  } catch {
    // See read().
  }
}

const subscribe = () => () => {};

/** Empty on the server and during hydration, then the saved values. */
export function useJoinDraft(): JoinDraft {
  return parse(useSyncExternalStore(subscribe, read, () => null));
}

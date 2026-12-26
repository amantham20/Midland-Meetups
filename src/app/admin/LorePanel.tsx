"use client";

import { useMemo, useState } from "react";
import { SearchIcon, SparkIcon } from "@/components/Icons";
import { contentState, type Memory } from "@/lib/types";
import { formatDateShort } from "@/lib/utils";
import {
  ContentStateBadge,
  EmptyState,
  FilterChips,
  ModerationButtons,
  SectionHeading,
} from "./ui";

type Filter = "live" | "hidden" | "pending" | "deleted" | "all";

/**
 * Every Lore Letter story on file, live or not. Hiding and deleting both take a
 * story off the archive for every member; a deleted one waits under Deleted
 * until an organizer restores or purges it.
 */
export function LorePanel({
  memories,
  busyId,
  onSetPublished,
  onDelete,
  onRestore,
  onPurge,
}: {
  /** All stories, approved or not, soft-deleted included, newest first. */
  memories: Memory[];
  busyId: string | null;
  onSetPublished: (memory: Memory, published: boolean) => void;
  onDelete: (memory: Memory) => void;
  onRestore: (memory: Memory) => void;
  onPurge: (memory: Memory) => void;
}) {
  const [filter, setFilter] = useState<Filter>("live");
  const [query, setQuery] = useState("");

  const counts = useMemo(
    () => ({
      all: memories.filter((m) => !m.deleted).length,
      live: memories.filter((m) => contentState(m) === "live").length,
      hidden: memories.filter((m) => contentState(m) === "hidden").length,
      pending: memories.filter((m) => contentState(m) === "pending").length,
      deleted: memories.filter((m) => contentState(m) === "deleted").length,
    }),
    [memories],
  );

  const visible = useMemo(() => {
    const q = query.trim().toLowerCase();
    return memories.filter((m) => {
      const state = contentState(m);
      // Deleted is its own view — it never pads the others.
      if (filter === "deleted" ? state !== "deleted" : state === "deleted") {
        return false;
      }
      if (filter !== "all" && filter !== "deleted" && state !== filter) {
        return false;
      }
      if (!q) return true;
      return [m.title, m.author, m.text]
        .filter(Boolean)
        .some((v) => v.toLowerCase().includes(q));
    });
  }, [memories, filter, query]);

  return (
    <section>
      <SectionHeading
        title="Lore Letter"
        count={memories.length}
        hint="Hide or delete a story to pull it off the archive for everyone. Either way the story stays here — deleted ones under Deleted, until you restore or purge them."
      />

      <div className="mb-5 flex flex-wrap items-center gap-3">
        <div className="relative min-w-[220px] flex-1">
          <SearchIcon className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2 text-muted" />
          <input
            className="field pl-9"
            type="search"
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            placeholder="Search title, storyteller, text…"
            aria-label="Search Lore Letter stories"
          />
        </div>
        <FilterChips<Filter>
          value={filter}
          onChange={setFilter}
          options={[
            { value: "live", label: "Live", count: counts.live },
            { value: "hidden", label: "Hidden", count: counts.hidden },
            { value: "pending", label: "Pending", count: counts.pending },
            { value: "deleted", label: "Deleted", count: counts.deleted },
            { value: "all", label: "All", count: counts.all },
          ]}
        />
      </div>

      {visible.length === 0 ? (
        <EmptyState
          icon={<SparkIcon className="h-5 w-5" />}
          title={
            memories.length === 0
              ? "No stories yet"
              : "Nothing matches those filters"
          }
          hint={
            memories.length === 0
              ? "Stories show up here as soon as someone sends one in from The Lore Letter."
              : "Try a different search term or another filter."
          }
        />
      ) : (
        <div className="space-y-3">
          {visible.map((m) => {
            const busy = busyId === m.id;
            return (
              <article key={m.id} className="card card-hover p-4">
                <div className="flex flex-wrap items-start justify-between gap-3">
                  <div className="min-w-0">
                    <div className="flex flex-wrap items-center gap-2">
                      <h3 className="font-display text-base font-bold text-ink">
                        {m.title || "Untitled"}
                      </h3>
                      <ContentStateBadge state={contentState(m)} />
                    </div>
                    <div className="mt-0.5 flex flex-wrap items-center gap-x-3 gap-y-1 text-sm text-muted">
                      <span>by {m.author || "someone"}</span>
                      {m.date && <span>{formatDateShort(m.date)}</span>}
                    </div>
                  </div>

                  <ModerationButtons
                    state={contentState(m)}
                    busy={busy}
                    onSetPublished={(published) => onSetPublished(m, published)}
                    onDelete={() => onDelete(m)}
                    onRestore={() => onRestore(m)}
                    onPurge={() => onPurge(m)}
                  />
                </div>

                {m.text && (
                  <p className="mt-2 line-clamp-4 text-sm leading-relaxed whitespace-pre-wrap text-ink/80">
                    {m.text}
                  </p>
                )}
              </article>
            );
          })}
        </div>
      )}
    </section>
  );
}

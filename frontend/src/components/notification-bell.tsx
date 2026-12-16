"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState } from "react";

import { apiRead, apiSend } from "@/lib/client-api";
import { formatDateTime } from "@/lib/format";
import type { Inbox } from "@/lib/types";
import { textLink } from "@/lib/ui";

const POLL_MS = 5000;

// FR-NOT-01/02, FR-RPT-07: the bell with the unread count, checked every 5
// seconds. When a new notification arrives the page's data is refreshed
// too, so dashboards and queues update without a reload.
export function NotificationBell() {
  const router = useRouter();
  const [inbox, setInbox] = useState<Inbox | null>(null);
  const [open, setOpen] = useState(false);
  const latest = useRef<number | null | undefined>(undefined);
  const panel = useRef<HTMLDivElement>(null);

  useEffect(() => {
    let active = true;
    async function poll() {
      if (document.visibilityState === "hidden") return;
      const result = await apiRead<Inbox>("/notifications");
      if (!active || !result.ok) return;
      setInbox(result.data);
      if (latest.current !== undefined && result.data.latest_id !== latest.current) router.refresh();
      latest.current = result.data.latest_id;
    }
    poll();
    const timer = setInterval(poll, POLL_MS);
    return () => {
      active = false;
      clearInterval(timer);
    };
  }, [router]);

  useEffect(() => {
    if (!open) return;
    function close(event: MouseEvent | KeyboardEvent) {
      if (event instanceof KeyboardEvent ? event.key === "Escape" : !panel.current?.contains(event.target as Node)) {
        setOpen(false);
      }
    }
    document.addEventListener("mousedown", close);
    document.addEventListener("keydown", close);
    return () => {
      document.removeEventListener("mousedown", close);
      document.removeEventListener("keydown", close);
    };
  }, [open]);

  async function markRead(path: string) {
    await apiSend(path);
    const result = await apiRead<Inbox>("/notifications");
    if (result.ok) setInbox(result.data);
  }

  const unread = inbox?.unread_count ?? 0;
  return (
    <div ref={panel} className="relative">
      <button
        type="button"
        aria-expanded={open}
        aria-haspopup="true"
        onClick={() => setOpen(!open)}
        className="relative flex size-8 items-center justify-center rounded-md transition-colors hover:bg-subtle focus-visible:outline-2 focus-visible:outline-brand"
      >
        <svg aria-hidden="true" viewBox="0 0 24 24" className="size-[1.15rem] fill-none stroke-ink stroke-[1.75]">
          <path d="M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9" />
          <path d="M10.3 21a1.94 1.94 0 0 0 3.4 0" />
        </svg>
        <span className="sr-only">Notifications{unread ? `, ${unread} unread` : ""}</span>
        {unread ? (
          <span
            aria-hidden="true"
            className="absolute -top-1 -right-1 min-w-4.5 rounded-full bg-danger px-1 text-center text-[0.65rem] leading-[1.125rem] font-semibold text-canvas tabular-nums"
          >
            {unread > 99 ? "99+" : unread}
          </span>
        ) : null}
      </button>
      {open ? (
        <div className="absolute right-0 z-20 mt-2 flex max-h-[70vh] w-[min(22rem,calc(100vw-2rem))] flex-col overflow-hidden rounded-lg border border-line bg-canvas shadow-[0_8px_24px_-6px_rgb(55_53_47/0.18)] motion-safe:animate-rise">
          <div className="flex items-center justify-between border-b border-line px-4 py-3">
            <p className="font-semibold text-ink">Notifications</p>
            {unread ? (
              <button type="button" className={`${textLink} text-sm`} onClick={() => markRead("/notifications/read")}>
                Mark all read
              </button>
            ) : null}
          </div>
          <ul className="overflow-y-auto overscroll-contain" aria-live="polite">
            {inbox?.items.length ? (
              inbox.items.map((item) => (
                <li key={item.notification_id} className="border-b border-line last:border-0">
                  <Link
                    href={item.link}
                    onClick={() => {
                      setOpen(false);
                      if (!item.read_at) markRead(`/notifications/${item.notification_id}/read`);
                    }}
                    className={`flex flex-col gap-0.5 px-4 py-3 hover:bg-subtle focus-visible:outline-2 focus-visible:outline-brand ${item.read_at ? "text-muted" : "text-ink"}`}
                  >
                    <span className={`break-words ${item.read_at ? "" : "font-medium"}`}>{item.message}</span>
                    <span className="text-xs text-muted">
                      {formatDateTime(item.created_at)}
                      {item.email_status === "FAILED" ? " · the email could not be delivered" : ""}
                    </span>
                  </Link>
                </li>
              ))
            ) : (
              <li className="px-4 py-6 text-center text-muted">No notifications yet.</li>
            )}
          </ul>
        </div>
      ) : null}
    </div>
  );
}

"use client";

import { useEffect, useRef, type ReactNode } from "react";

// An in-page modal dialog (UI-04: never a browser alert). Uses the native
// <dialog>, which traps focus, closes on Escape and returns focus afterwards.
export function Dialog({
  open,
  title,
  onClose,
  children,
}: {
  open: boolean;
  title: string;
  onClose: () => void;
  children: ReactNode;
}) {
  const ref = useRef<HTMLDialogElement>(null);

  useEffect(() => {
    const dialog = ref.current;
    if (!dialog) return;
    if (open && !dialog.open) dialog.showModal();
    if (!open && dialog.open) dialog.close();
  }, [open]);

  return (
    <dialog
      ref={ref}
      aria-labelledby="dialog-title"
      onClose={onClose}
      className="m-auto max-h-[calc(100dvh-2rem)] w-[min(32rem,calc(100%-2rem))] overflow-y-auto overscroll-contain rounded-xl border border-line bg-canvas p-0 text-body shadow-[0_16px_48px_-12px_rgb(55_53_47/0.3)] backdrop:bg-ink/25 backdrop:backdrop-blur-[2px] motion-safe:animate-rise"
    >
      {open ? (
        <div className="flex flex-col gap-4 p-6">
          <div className="flex items-start justify-between gap-4">
            <h2 id="dialog-title" className="text-lg font-semibold text-ink">
              {title}
            </h2>
            <button
              type="button"
              onClick={onClose}
              aria-label="Close"
              className="-m-1 rounded-lg p-1 text-muted hover:text-ink focus-visible:outline-2 focus-visible:outline-brand"
            >
              <span aria-hidden="true" className="block text-xl leading-none">
                ×
              </span>
            </button>
          </div>
          {children}
        </div>
      ) : null}
    </dialog>
  );
}

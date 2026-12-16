// Shared Tailwind class lists, so every screen's controls look and behave
// the same (docs/ui-guidelines.md). Tokens only, no raw colours.

const focus =
  "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brand";

// Controls ease their colours and give a little on press. Only colours,
// opacity and transform are animated, and motion-safe: keeps the press
// still when the user asks for reduced motion.
const motion =
  "transition-[background-color,border-color,color,opacity,transform] duration-150 ease-out motion-safe:active:scale-[0.98]";

export const inputClass =
  "w-full rounded-md border border-line bg-canvas px-3 py-2 text-body placeholder:text-muted " +
  "transition-[border-color,box-shadow] duration-150 hover:border-muted/40 " +
  "focus:border-brand focus:outline-none focus:ring-3 focus:ring-brand/15 " +
  "aria-invalid:border-danger disabled:bg-subtle disabled:text-muted";

// Buttons: filled blue for the main action, a quiet bordered one for the rest.
export const primaryButton =
  "inline-flex items-center justify-center gap-2 rounded-md bg-brand px-4 py-2 text-sm font-medium text-canvas " +
  "shadow-xs hover:bg-brand/90 disabled:cursor-not-allowed disabled:opacity-50 " +
  `${motion} ${focus}`;

export const secondaryButton =
  "inline-flex items-center justify-center gap-2 rounded-md border border-line bg-canvas px-3.5 py-2 text-sm " +
  "font-medium text-ink hover:bg-subtle disabled:cursor-not-allowed disabled:opacity-50 " +
  `${motion} ${focus}`;

export const dangerButton =
  "inline-flex items-center justify-center gap-2 rounded-md bg-danger px-4 py-2 text-sm font-medium text-canvas " +
  "hover:bg-danger/90 disabled:cursor-not-allowed disabled:opacity-50 " +
  `${motion} ${focus}`;

// Links read as text with a soft underline that darkens on hover.
export const textLink =
  "font-medium text-ink underline decoration-ink/25 underline-offset-4 transition-colors hover:decoration-ink " +
  focus;

export const card = "rounded-lg border border-line bg-canvas p-4";

// A quiet text button in a card's action bar (comments, reply, report).
export const actionButton =
  "inline-flex items-center gap-1.5 rounded-md px-2 py-1 text-xs font-medium text-muted hover:bg-subtle hover:text-ink " +
  `${motion} ${focus}`;

// A row in a navigation list (sidebar links, filters).
export const navItem = (active: boolean) =>
  "flex items-center gap-2.5 rounded-md px-2.5 py-1.5 text-sm transition-colors duration-150 " +
  (active ? "bg-subtle font-medium text-ink " : "text-muted hover:bg-subtle hover:text-ink ") +
  focus;

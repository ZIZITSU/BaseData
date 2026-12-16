// Shared Tailwind class lists, so every screen's controls look and behave
// the same (docs/ui-guidelines.md). Tokens only, no raw colours.

const focus =
  "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-brand";

export const inputClass =
  "w-full rounded-md border border-line bg-canvas px-3 py-2 text-body placeholder:text-muted " +
  "hover:border-brand focus:border-brand focus:outline-none focus-visible:ring-2 focus-visible:ring-brand/20 " +
  "aria-invalid:border-danger disabled:bg-subtle disabled:text-muted";

// Buttons are pills: filled blue for the main action, outlined for the rest.
export const primaryButton =
  "inline-flex items-center justify-center gap-2 rounded-full bg-brand px-5 py-2 font-bold text-canvas " +
  "transition-opacity hover:opacity-90 disabled:cursor-not-allowed disabled:opacity-50 " +
  focus;

export const secondaryButton =
  "inline-flex items-center justify-center gap-2 rounded-full border border-brand bg-canvas px-4 py-2 " +
  "font-bold text-brand transition-colors hover:bg-brand/5 disabled:cursor-not-allowed disabled:opacity-50 " +
  focus;

export const dangerButton =
  "inline-flex items-center justify-center gap-2 rounded-full bg-danger px-4 py-2 font-bold text-canvas " +
  "transition-opacity hover:opacity-90 disabled:cursor-not-allowed disabled:opacity-50 " +
  focus;

export const textLink = "font-medium text-brand hover:underline " + focus;

export const card = "rounded-md border border-line bg-canvas p-4";

// A quiet text button in a card's action bar (comments, reply, report).
export const actionButton =
  "inline-flex items-center gap-1.5 rounded-sm px-2 py-1 text-xs font-bold text-muted hover:bg-subtle " +
  focus;

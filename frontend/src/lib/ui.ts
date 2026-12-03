// Shared Tailwind class lists, so every screen's controls look and behave
// the same (docs/ui-guidelines.md). Tokens only, no raw colours.

const focus =
  "focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ink";

export const inputClass =
  "w-full rounded-xl border border-line bg-canvas px-3.5 py-2.5 text-body placeholder:text-muted " +
  "focus:border-ink focus:outline-none focus-visible:ring-2 focus-visible:ring-ink/20 " +
  "aria-invalid:border-danger disabled:bg-subtle disabled:text-muted";

export const primaryButton =
  "inline-flex items-center justify-center gap-2 rounded-xl bg-ink px-5 py-3 font-semibold text-canvas " +
  "transition-opacity hover:opacity-85 disabled:cursor-not-allowed disabled:opacity-50 " +
  focus;

export const secondaryButton =
  "inline-flex items-center justify-center gap-2 rounded-xl border border-line bg-canvas px-4 py-2.5 " +
  "font-medium text-ink transition-colors hover:bg-subtle disabled:cursor-not-allowed disabled:opacity-50 " +
  focus;

export const dangerButton =
  "inline-flex items-center justify-center gap-2 rounded-xl bg-danger px-4 py-2.5 font-semibold text-canvas " +
  "transition-opacity hover:opacity-85 disabled:cursor-not-allowed disabled:opacity-50 " +
  focus;

export const textLink = "font-medium text-ink underline underline-offset-4 hover:no-underline " + focus;

export const card = "rounded-2xl border border-line bg-canvas p-4";

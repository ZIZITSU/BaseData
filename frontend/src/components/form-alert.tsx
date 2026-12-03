// A form-level message (errors not tied to one field, or a success note).
// Announced to screen readers when it appears.
export function FormAlert({ message, tone = "error" }: { message?: string | null; tone?: "error" | "info" }) {
  return (
    <div role="status" aria-live="polite">
      {message ? (
        <p
          className={
            tone === "error"
              ? "rounded-xl border border-danger/30 bg-danger/5 px-4 py-3 text-danger"
              : "rounded-xl bg-subtle px-4 py-3 text-body"
          }
        >
          {message}
        </p>
      ) : null}
    </div>
  );
}

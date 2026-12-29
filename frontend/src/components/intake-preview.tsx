import { PRIORITY_LABELS, type IntakeSuggestion } from "@/lib/types";

export function IntakePreview({
  suggestion,
  categoryName,
}: {
  suggestion: IntakeSuggestion;
  categoryName?: string | null;
}) {
  return (
    <section aria-label="Intake suggestion" className="flex flex-col gap-1 rounded-md bg-subtle px-4 py-3 text-sm">
      <h2 className="font-semibold">Intake suggestion</h2>
      <p className="break-words">{suggestion.title}</p>
      <p className="whitespace-pre-line break-words">{suggestion.description}</p>
      <p className="text-muted">
        {categoryName ?? "Category needs review"}
        {suggestion.department_name && ` · ${suggestion.department_name}`}
        {` · ${PRIORITY_LABELS[suggestion.priority]} priority`}
      </p>
      {suggestion.emergency && <p>Possible emergency</p>}
      {suggestion.sensitive && <p>Potentially sensitive</p>}
    </section>
  );
}

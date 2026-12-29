"use client";

import { useState } from "react";

import { Field, fieldAria } from "@/components/field";
import type { Category } from "@/lib/types";
import type { Errors } from "@/lib/validation";
import { inputClass } from "@/lib/ui";

// Category, title, description and location: shared by the New Complaint
// and Edit forms (SRS 8.1.4 limits shown as hints and counters).

export function categoryLabel(category: Category, categories: Category[]): string {
  const parent = categories.find((c) => c.category_id === category.parent_id);
  return parent ? `${parent.name} › ${category.name}` : category.name;
}

export function ComplaintFields({
  categories,
  errors,
  initial,
  onCategoryChange,
  compact = false,
  titlePreview,
  descriptionPreview,
}: {
  categories: Category[];
  compact?: boolean;
  titlePreview?: string;
  descriptionPreview?: string;
  errors: Errors;
  initial?: { title: string; description: string; category_id: number; location: string | null };
  onCategoryChange?: (category: Category | undefined) => void;
}) {
  const [categoryId, setCategoryId] = useState(initial?.category_id ? String(initial.category_id) : "");
  const [titleLength, setTitleLength] = useState(initial?.title.length ?? 0);
  const [descriptionLength, setDescriptionLength] = useState(initial?.description.length ?? 0);
  const selected = categories.find((c) => String(c.category_id) === categoryId);

  const categoryField = (
    <Field
      name="category_id"
      label="Category"
      required={!compact}
      error={errors.category_id}
      hint={compact ? undefined : selected?.description ?? "Choose the closest match; the reviewer can correct it."}
    >
      <select
        {...fieldAria("category_id", errors.category_id, !compact)}
        className={inputClass}
        value={categoryId}
        onChange={(event) => {
          setCategoryId(event.target.value);
          onCategoryChange?.(categories.find((c) => String(c.category_id) === event.target.value));
        }}
      >
        <option value="" disabled>
          Select a category
        </option>
        {categories.map((category) => (
          <option key={category.category_id} value={category.category_id}>
            {categoryLabel(category, categories)}
          </option>
        ))}
      </select>
    </Field>
  );

  return (
    <>
      {!compact && categoryField}
      <Field name="title" label="Title" required error={errors.title} hint={compact ? undefined : `${titleLength}/100 characters (at least 10)`}>
        <input
          {...fieldAria("title", errors.title, !compact)}
          className={inputClass}
          maxLength={100}
          defaultValue={initial?.title}
          onChange={(event) => setTitleLength(event.target.value.length)}
          placeholder={titlePreview || "e.g. Broken fan in Room 301"}
          autoComplete="off"
        />
      </Field>
      <Field
        name="description"
        label="Description"
        required={!compact}
        error={errors.description}
        hint={compact ? undefined : `${descriptionLength.toLocaleString("en")}/5,000 characters (at least 30)`}
      >
        <textarea
          {...fieldAria("description", errors.description, !compact)}
          className={`${inputClass} ${compact ? "min-h-20" : "min-h-32"}`}
          rows={compact ? 2 : undefined}
          maxLength={5000}
          defaultValue={initial?.description}
          onChange={(event) => setDescriptionLength(event.target.value.length)}
          placeholder={descriptionPreview || "Briefly explain what happened."}
        />
      </Field>
      {compact && categoryField}
      <Field
        name="location"
        label={compact ? "Location (optional)" : "Location"}
        error={errors.location}
        hint={compact ? undefined : "Optional, up to 150 characters"}
      >
        <input
          {...fieldAria("location", errors.location, !compact)}
          className={inputClass}
          maxLength={150}
          defaultValue={initial?.location ?? ""}
          placeholder="Academic Building 1, room 301…"
          autoComplete="off"
        />
      </Field>
    </>
  );
}

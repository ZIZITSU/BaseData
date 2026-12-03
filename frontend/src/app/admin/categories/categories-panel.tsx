"use client";

import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import type { AdminCategory, Department } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";

// FR-TEN-05: complaint categories, one level of sub-categories, a sensitive
// flag (forces complaints private, BR-06) and a default department. A new
// category gets the default SLA targets (SRS 4.4).
export function CategoriesPanel({ categories, departments }: { categories: AdminCategory[]; departments: Department[] }) {
  const [editing, setEditing] = useState<AdminCategory | null | undefined>(undefined);
  const nameOf = (id: number | null, list: { id: number; name: string }[]) =>
    id === null ? "—" : (list.find((item) => item.id === id)?.name ?? "—");
  const categoryNames = categories.map((c) => ({ id: c.category_id, name: c.name }));
  const departmentNames = departments.map((d) => ({ id: d.department_id, name: d.name }));

  return (
    <>
      <div className="flex items-center justify-between gap-4">
        <p className="text-muted">Every change is written to the action log with the old and new values.</p>
        <button type="button" className={primaryButton} onClick={() => setEditing(null)}>
          <span aria-hidden="true">+</span> New category
        </button>
      </div>
      {categories.length === 0 ? (
        <p className="rounded-xl bg-subtle px-4 py-3">No categories yet. Complainants need at least one to file.</p>
      ) : (
        <table className="w-full text-left">
          <thead className="border-b border-line text-sm text-muted">
            <tr>
              <th scope="col" className="py-2 font-medium">Name</th>
              <th scope="col" className="py-2 font-medium">Parent</th>
              <th scope="col" className="py-2 font-medium">Default department</th>
              <th scope="col" className="py-2 font-medium">Sensitive</th>
              <th scope="col" className="py-2 font-medium">Site visit</th>
              <th scope="col" className="py-2 font-medium">Status</th>
              <th scope="col" className="py-2 font-medium"><span className="sr-only">Actions</span></th>
            </tr>
          </thead>
          <tbody>
            {categories.map((category) => (
              <tr key={category.category_id} className="border-b border-line">
                <td className={`py-2.5 text-ink ${category.parent_id ? "pl-4" : ""}`}>{category.name}</td>
                <td className="py-2.5">{nameOf(category.parent_id, categoryNames)}</td>
                <td className="py-2.5">
                  {category.default_department_id === null ? (
                    <span className="text-muted">Decided at review</span>
                  ) : (
                    nameOf(category.default_department_id, departmentNames)
                  )}
                </td>
                <td className={`py-2.5 ${category.is_sensitive ? "font-semibold text-ink" : ""}`}>
                  {category.is_sensitive ? "Yes" : "No"}
                </td>
                <td className="py-2.5">{category.requires_site_visit ? "Yes" : "No"}</td>
                <td className="py-2.5">{category.is_active ? "Active" : "Inactive"}</td>
                <td className="py-2.5 text-right">
                  <button type="button" className={`${secondaryButton} py-1.5 text-sm`} onClick={() => setEditing(category)}>
                    Edit <span className="sr-only">{category.name}</span>
                  </button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      <Dialog
        open={editing !== undefined}
        title={editing ? `Edit ${editing.name}` : "New category"}
        onClose={() => setEditing(undefined)}
      >
        {editing !== undefined ? (
          <CategoryForm
            key={editing?.category_id ?? "new"}
            category={editing}
            categories={categories}
            departments={departments}
            onDone={() => setEditing(undefined)}
          />
        ) : null}
      </Dialog>
    </>
  );
}

function CategoryForm({
  category,
  categories,
  departments,
  onDone,
}: {
  category: AdminCategory | null;
  categories: AdminCategory[];
  departments: Department[];
  onDone: () => void;
}) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);
  // Possible parents: other active top-level categories.
  const parents = categories.filter((c) => c.parent_id === null && c.is_active && c.category_id !== category?.category_id);
  const activeDepartments = departments.filter((d) => d.is_active || d.department_id === category?.default_department_id);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const name = String(form.get("name") ?? "").trim();
    if (!name) {
      setErrors({ name: "Please enter a name" });
      return;
    }
    const optionalId = (field: string) => (form.get(field) ? Number(form.get(field)) : null);
    const body = {
      name,
      description: String(form.get("description") ?? "").trim() || null,
      parent_id: optionalId("parent_id"),
      default_department_id: optionalId("default_department_id"),
      is_sensitive: form.get("is_sensitive") === "on",
      requires_site_visit: form.get("requires_site_visit") === "on",
    };
    if (category) send(`/admin/categories/${category.category_id}`, { ...body, is_active: form.get("is_active") === "on" }, "PUT");
    else send("/admin/categories", body);
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4" noValidate>
      <FormAlert message={errors.form} />
      <Field name="name" label="Name" required error={errors.name}>
        <input {...fieldAria("name", errors.name)} className={inputClass} defaultValue={category?.name} maxLength={50} autoComplete="off" />
      </Field>
      <Field name="description" label="Examples" error={errors.description} hint="Shown under the category on the New Complaint form">
        <input
          {...fieldAria("description", errors.description, true)}
          className={inputClass}
          defaultValue={category?.description ?? ""}
          maxLength={200}
          placeholder="Lights, fans, sockets, power cuts…"
          autoComplete="off"
        />
      </Field>
      <Field name="parent_id" label="Parent category" error={errors.parent_id}>
        <select {...fieldAria("parent_id", errors.parent_id)} className={inputClass} defaultValue={category?.parent_id ?? ""}>
          <option value="">None (top level)</option>
          {parents.map((parent) => (
            <option key={parent.category_id} value={parent.category_id}>
              {parent.name}
            </option>
          ))}
        </select>
      </Field>
      <Field name="default_department_id" label="Default department" error={errors.default_department_id}>
        <select
          {...fieldAria("default_department_id", errors.default_department_id)}
          className={inputClass}
          defaultValue={category?.default_department_id ?? ""}
        >
          <option value="">Decided at review</option>
          {activeDepartments.map((department) => (
            <option key={department.department_id} value={department.department_id}>
              {department.name}
            </option>
          ))}
        </select>
      </Field>
      <label className="flex items-start gap-2">
        <input type="checkbox" name="is_sensitive" defaultChecked={category?.is_sensitive} className="mt-1 size-4 accent-ink" />
        <span>Sensitive: complaints are always private and go only to designated reviewers</span>
      </label>
      <label className="flex items-center gap-2">
        <input type="checkbox" name="requires_site_visit" defaultChecked={category?.requires_site_visit} className="size-4 accent-ink" />
        Needs a site visit
      </label>
      {category ? (
        <label className="flex items-center gap-2">
          <input type="checkbox" name="is_active" defaultChecked={category.is_active} className="size-4 accent-ink" />
          Active (inactive categories are hidden from the New Complaint form)
        </label>
      ) : null}
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>Cancel</button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : category ? "Save category" : "Add category"}
        </button>
      </div>
    </form>
  );
}

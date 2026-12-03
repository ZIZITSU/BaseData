"use client";

import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import type { Department } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";

// FR-TEN-04: departments of the institution. Never deleted: a department
// that is no longer used is marked inactive.
export function DepartmentsPanel({ departments }: { departments: Department[] }) {
  // undefined: closed; null: new department; otherwise the one being edited.
  const [editing, setEditing] = useState<Department | null | undefined>(undefined);

  return (
    <>
      <div className="flex items-center justify-between gap-4">
        <p className="text-muted">Every change is written to the action log with the old and new values.</p>
        <button type="button" className={primaryButton} onClick={() => setEditing(null)}>
          <span aria-hidden="true">+</span> New department
        </button>
      </div>
      {departments.length === 0 ? (
        <p className="rounded-xl bg-subtle px-4 py-3">No departments yet. Add the first one.</p>
      ) : (
        <table className="w-full text-left">
          <thead className="border-b border-line text-sm text-muted">
            <tr>
              <th scope="col" className="py-2 font-medium">Name</th>
              <th scope="col" className="py-2 font-medium">Type</th>
              <th scope="col" className="py-2 font-medium">Status</th>
              <th scope="col" className="py-2 font-medium"><span className="sr-only">Actions</span></th>
            </tr>
          </thead>
          <tbody>
            {departments.map((department) => (
              <tr key={department.department_id} className="border-b border-line">
                <td className="py-2.5 text-ink">{department.name}</td>
                <td className="py-2.5">{department.type === "ACADEMIC" ? "Academic" : "Administrative"}</td>
                <td className="py-2.5">{department.is_active ? "Active" : "Inactive"}</td>
                <td className="py-2.5 text-right">
                  <button type="button" className={`${secondaryButton} py-1.5 text-sm`} onClick={() => setEditing(department)}>
                    Edit <span className="sr-only">{department.name}</span>
                  </button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      <Dialog
        open={editing !== undefined}
        title={editing ? `Edit ${editing.name}` : "New department"}
        onClose={() => setEditing(undefined)}
      >
        {editing !== undefined ? (
          <DepartmentForm key={editing?.department_id ?? "new"} department={editing} onDone={() => setEditing(undefined)} />
        ) : null}
      </Dialog>
    </>
  );
}

function DepartmentForm({ department, onDone }: { department: Department | null; onDone: () => void }) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const name = String(form.get("name") ?? "").trim();
    if (!name) {
      setErrors({ name: "Please enter a name" });
      return;
    }
    const body = { name, type: form.get("type") };
    if (department) send(`/admin/departments/${department.department_id}`, { ...body, is_active: form.get("is_active") === "on" }, "PUT");
    else send("/admin/departments", body);
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4" noValidate>
      <FormAlert message={errors.form} />
      <Field name="name" label="Name" required error={errors.name}>
        <input {...fieldAria("name", errors.name)} className={inputClass} defaultValue={department?.name} maxLength={100} autoComplete="off" />
      </Field>
      <Field name="type" label="Type" required>
        <select {...fieldAria("type")} className={inputClass} defaultValue={department?.type ?? "ADMINISTRATIVE"}>
          <option value="ACADEMIC">Academic</option>
          <option value="ADMINISTRATIVE">Administrative</option>
        </select>
      </Field>
      {department ? (
        <label className="flex items-center gap-2">
          <input type="checkbox" name="is_active" defaultChecked={department.is_active} className="size-4 accent-ink" />
          Active (inactive departments get no new complaints or staff)
        </label>
      ) : null}
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>Cancel</button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : department ? "Save department" : "Add department"}
        </button>
      </div>
    </form>
  );
}

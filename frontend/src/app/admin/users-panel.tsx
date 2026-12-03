"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import { ROLE_LABELS, type AdminCategory, type Department, type Role, type StaffUser } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { checkEmail, checkFullName, checkUsername, type Errors } from "@/lib/validation";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";

const STAFF_ROLES: Role[] = ["AUTHORITY", "MANAGEMENT", "WORKER", "INSTITUTION_ADMIN"];
const STATUS_LABELS: Record<StaffUser["status"], string> = {
  PENDING_VERIFICATION: "Invited / not verified",
  ACTIVE: "Active",
  SUSPENDED: "Suspended",
  DEACTIVATED: "Deactivated",
};

type Dialogs =
  | { kind: "invite" }
  | { kind: "edit"; user: StaffUser }
  | { kind: "deactivate"; user: StaffUser }
  | null;

// FR-TEN-07/08: staff are invited with one role, a department and skills;
// complainants register themselves. Accounts are deactivated, never deleted.
export function UsersPanel({
  adminId,
  users,
  departments,
  categories,
}: {
  adminId: number;
  users: StaffUser[];
  departments: Department[];
  categories: AdminCategory[];
}) {
  const router = useRouter();
  const [dialog, setDialog] = useState<Dialogs>(null);
  const [notice, setNotice] = useState<{ text: string; tone: "error" | "info" } | null>(null);
  const departmentName = (id: number | null) => departments.find((d) => d.department_id === id)?.name ?? "—";

  async function resendInvitation(user: StaffUser) {
    const result = await apiSend(`/admin/users/${user.user_id}/invitation`);
    setNotice(
      result.ok
        ? { text: `A new invitation was emailed to ${user.email}.`, tone: "info" }
        : { text: result.error.detail, tone: "error" },
    );
  }

  async function deactivate(user: StaffUser) {
    const result = await apiSend(`/admin/users/${user.user_id}/deactivate`);
    if (!result.ok) return result.error.detail;
    setDialog(null);
    router.refresh();
    return null;
  }

  return (
    <>
      <div className="flex items-center justify-between gap-4">
        <p className="text-muted">Complainants register themselves with their institution email.</p>
        <button type="button" className={primaryButton} onClick={() => setDialog({ kind: "invite" })}>
          <span aria-hidden="true">+</span> Invite staff
        </button>
      </div>
      <FormAlert message={notice?.text} tone={notice?.tone} />
      <table className="w-full text-left">
        <thead className="border-b border-line text-sm text-muted">
          <tr>
            <th scope="col" className="py-2 font-medium">Name</th>
            <th scope="col" className="py-2 font-medium">Role</th>
            <th scope="col" className="py-2 font-medium">Department</th>
            <th scope="col" className="py-2 font-medium">Status</th>
            <th scope="col" className="py-2 font-medium"><span className="sr-only">Actions</span></th>
          </tr>
        </thead>
        <tbody>
          {users.map((user) => {
            const isStaff = user.role !== "COMPLAINANT";
            return (
              <tr key={user.user_id} className="border-b border-line align-top">
                <td className="py-2.5">
                  <span className="block text-ink">{user.full_name}</span>
                  <span className="block text-sm break-all text-muted">{user.email}</span>
                </td>
                <td className="py-2.5">
                  {ROLE_LABELS[user.role]}
                  {user.is_sensitive_reviewer ? <span className="block text-sm text-muted">Sensitive reviewer</span> : null}
                  {user.designation ? <span className="block text-sm text-muted">{user.designation}</span> : null}
                </td>
                <td className="py-2.5">{departmentName(user.department_id)}</td>
                <td className="py-2.5">{STATUS_LABELS[user.status]}</td>
                <td className="py-2.5">
                  <div className="flex flex-wrap justify-end gap-2">
                    {isStaff && user.status !== "DEACTIVATED" ? (
                      <button type="button" className={`${secondaryButton} py-1.5 text-sm`} onClick={() => setDialog({ kind: "edit", user })}>
                        Edit <span className="sr-only">{user.full_name}</span>
                      </button>
                    ) : null}
                    {isStaff && user.status === "PENDING_VERIFICATION" ? (
                      <button type="button" className={`${secondaryButton} py-1.5 text-sm`} onClick={() => resendInvitation(user)}>
                        Resend invitation <span className="sr-only">to {user.full_name}</span>
                      </button>
                    ) : null}
                    {user.status !== "DEACTIVATED" && user.user_id !== adminId ? (
                      <button
                        type="button"
                        className={`${secondaryButton} py-1.5 text-sm text-danger`}
                        onClick={() => setDialog({ kind: "deactivate", user })}
                      >
                        Deactivate <span className="sr-only">{user.full_name}</span>
                      </button>
                    ) : null}
                  </div>
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>

      <Dialog
        open={dialog?.kind === "invite" || dialog?.kind === "edit"}
        title={dialog?.kind === "edit" ? `Edit ${dialog.user.full_name}` : "Invite staff"}
        onClose={() => setDialog(null)}
      >
        {dialog?.kind === "invite" || dialog?.kind === "edit" ? (
          <StaffForm
            key={dialog.kind === "edit" ? dialog.user.user_id : "invite"}
            user={dialog.kind === "edit" ? dialog.user : null}
            departments={departments}
            categories={categories}
            onDone={() => {
              if (dialog.kind === "invite") setNotice({ text: "Invitation sent. The link works for 7 days.", tone: "info" });
              setDialog(null);
            }}
          />
        ) : null}
      </Dialog>
      <ConfirmDialog
        open={dialog?.kind === "deactivate"}
        title={dialog?.kind === "deactivate" ? `Deactivate ${dialog.user.full_name}?` : ""}
        message="They are signed out everywhere and can no longer sign in. Everything they filed or handled is kept."
        confirmLabel="Deactivate account"
        onConfirm={() => (dialog?.kind === "deactivate" ? deactivate(dialog.user) : Promise.resolve(null))}
        onClose={() => setDialog(null)}
      />
    </>
  );
}

function StaffForm({
  user,
  departments,
  categories,
  onDone,
}: {
  user: StaffUser | null;
  departments: Department[];
  categories: AdminCategory[];
  onDone: () => void;
}) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);
  const [role, setRole] = useState<Role>(user?.role ?? "AUTHORITY");
  const activeDepartments = departments.filter((d) => d.is_active || d.department_id === user?.department_id);
  const skillOptions = categories.filter((c) => c.is_active);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const value = (name: string) => String(form.get(name) ?? "").trim();
    const found: Errors = {};
    if (!user) {
      const checks: [string, string | null][] = [
        ["full_name", checkFullName(value("full_name"))],
        ["username", checkUsername(value("username"))],
        ["email", checkEmail(value("email"))],
      ];
      for (const [name, message] of checks) if (message) found[name] = message;
    }
    if ((role === "MANAGEMENT" || role === "WORKER") && !value("department_id"))
      found.department_id = "Choose a department for this role";
    setErrors(found);
    if (Object.keys(found).length > 0) return;

    const change = {
      role,
      department_id: value("department_id") ? Number(value("department_id")) : null,
      designation: value("designation") || null,
      is_sensitive_reviewer: role === "AUTHORITY" && form.get("is_sensitive_reviewer") === "on",
      skill_category_ids: role === "WORKER" ? form.getAll("skills").map(Number) : [],
    };
    if (user) send(`/admin/users/${user.user_id}`, change, "PUT");
    else
      send("/admin/users", {
        ...change,
        full_name: value("full_name"),
        username: value("username").toLowerCase(),
        email: value("email"),
      });
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-4" noValidate>
      <FormAlert message={errors.form} />
      {user ? null : (
        <>
          <Field name="full_name" label="Full name" required error={errors.full_name}>
            <input {...fieldAria("full_name", errors.full_name)} className={inputClass} autoComplete="off" />
          </Field>
          <Field name="username" label="Username" required error={errors.username}>
            <input {...fieldAria("username", errors.username)} className={inputClass} autoComplete="off" autoCapitalize="none" spellCheck={false} />
          </Field>
          <Field name="email" label="Email" required error={errors.email}>
            <input {...fieldAria("email", errors.email)} type="email" className={inputClass} autoComplete="off" spellCheck={false} />
          </Field>
        </>
      )}
      <Field name="role" label="Role" required error={errors.role}>
        <select
          {...fieldAria("role", errors.role)}
          className={inputClass}
          value={role}
          onChange={(event) => setRole(event.target.value as Role)}
        >
          {STAFF_ROLES.map((option) => (
            <option key={option} value={option}>
              {ROLE_LABELS[option]}
            </option>
          ))}
        </select>
      </Field>
      <Field
        name="department_id"
        label="Department"
        required={role === "MANAGEMENT" || role === "WORKER"}
        error={errors.department_id}
      >
        <select {...fieldAria("department_id", errors.department_id)} className={inputClass} defaultValue={user?.department_id ?? ""}>
          <option value="">None</option>
          {activeDepartments.map((department) => (
            <option key={department.department_id} value={department.department_id}>
              {department.name}
            </option>
          ))}
        </select>
      </Field>
      <Field name="designation" label="Designation" error={errors.designation}>
        <input
          {...fieldAria("designation", errors.designation)}
          className={inputClass}
          defaultValue={user?.designation ?? ""}
          maxLength={100}
          placeholder="Electrician, Assistant Registrar…"
          autoComplete="off"
        />
      </Field>
      {role === "AUTHORITY" ? (
        <label className="flex items-start gap-2">
          <input
            type="checkbox"
            name="is_sensitive_reviewer"
            defaultChecked={user?.is_sensitive_reviewer}
            className="mt-1 size-4 accent-ink"
          />
          <span>Reviews sensitive complaints (harassment, ragging, misconduct)</span>
        </label>
      ) : null}
      {role === "WORKER" ? (
        <fieldset className="flex flex-col gap-2">
          <legend className="mb-1 font-medium text-ink">Skills</legend>
          <div className="grid max-h-48 grid-cols-2 gap-2 overflow-y-auto">
            {skillOptions.map((category) => (
              <label key={category.category_id} className="flex items-center gap-2">
                <input
                  type="checkbox"
                  name="skills"
                  value={category.category_id}
                  defaultChecked={user?.skill_category_ids.includes(category.category_id)}
                  className="size-4 accent-ink"
                />
                {category.name}
              </label>
            ))}
          </div>
          {errors.skill_category_ids ? <p className="text-sm text-danger">{errors.skill_category_ids}</p> : null}
        </fieldset>
      ) : null}
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>Cancel</button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : user ? "Save changes" : "Send invitation"}
        </button>
      </div>
    </form>
  );
}

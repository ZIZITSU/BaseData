"use client";

import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import type { PlatformInstitution } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { checkEmail, checkFullName, checkUsername, type Errors } from "@/lib/validation";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";

export function InstitutionsPanel({ institutions }: { institutions: PlatformInstitution[] }) {
  const [creating, setCreating] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);

  return (
    <>
      <div className="flex items-center justify-between gap-4">
        <p className="text-muted">Each institution is configured by its own Institution Admin.</p>
        <button type="button" className={primaryButton} onClick={() => setCreating(true)}>
          <span aria-hidden="true">+</span> New institution
        </button>
      </div>
      <FormAlert tone="info" message={notice} />
      <table className="w-full text-left">
        <thead className="border-b border-line text-sm text-muted">
          <tr>
            <th scope="col" className="py-2 font-medium">Name</th>
            <th scope="col" className="py-2 font-medium">Short code</th>
            <th scope="col" className="py-2 font-medium">Email domains</th>
            <th scope="col" className="py-2 font-medium">Status</th>
          </tr>
        </thead>
        <tbody>
          {institutions.map((institution) => (
            <tr key={institution.institution_id} className="border-b border-line">
              <td className="py-2.5 text-ink">{institution.name}</td>
              <td className="py-2.5 font-mono">{institution.short_code}</td>
              <td className="py-2.5">{institution.domains.join(", ")}</td>
              <td className="py-2.5">{institution.status === "ACTIVE" ? "Active" : "Suspended"}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <Dialog open={creating} title="New institution" onClose={() => setCreating(false)}>
        {creating ? (
          <InstitutionForm
            onDone={() => {
              setCreating(false);
              setNotice("Institution created. Its Admin was emailed an invitation link.");
            }}
            onCancel={() => setCreating(false)}
          />
        ) : null}
      </Dialog>
    </>
  );
}

function InstitutionForm({ onDone, onCancel }: { onDone: () => void; onCancel: () => void }) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const value = (name: string) => String(form.get(name) ?? "").trim();
    const domains = value("domains")
      .split(/[\s,]+/)
      .map((domain) => domain.toLowerCase())
      .filter(Boolean);

    const found: Errors = {};
    if (!value("name")) found.name = "Please enter a name";
    if (!/^[A-Za-z0-9]{2,10}$/.test(value("short_code"))) found.short_code = "Short code must be 2–10 letters or digits";
    if (domains.length === 0) found.domains = "Add at least one email domain";
    const checks: [string, string | null][] = [
      ["admin_full_name", checkFullName(value("admin_full_name"))],
      ["admin_username", checkUsername(value("admin_username"))],
      ["admin_email", checkEmail(value("admin_email"))],
    ];
    for (const [name, message] of checks) if (message) found[name] = message;
    // Same rule as the database (trg_app_user_email_domain), for instant feedback.
    const adminDomain = value("admin_email").split("@")[1]?.toLowerCase();
    if (!found.admin_email && domains.length > 0 && !domains.includes(adminDomain ?? "")) {
      found.admin_email = `The email address must end in ${domains.map((d) => "@" + d).join(" or ")}`;
    }
    setErrors(found);
    if (Object.keys(found).length > 0) return;

    send("/platform/institutions", {
      name: value("name"),
      short_code: value("short_code"),
      domains,
      admin_full_name: value("admin_full_name"),
      admin_username: value("admin_username").toLowerCase(),
      admin_email: value("admin_email"),
    });
  }

  // The database reports admin fields under their app_user names.
  const adminError = (field: string) => errors[`admin_${field}`] ?? errors[field];

  return (
    <form onSubmit={submit} className="flex flex-col gap-4" noValidate>
      <FormAlert message={errors.form} />
      <Field name="name" label="Name" required error={errors.name}>
        <input {...fieldAria("name", errors.name)} className={inputClass} autoComplete="off" />
      </Field>
      <Field name="short_code" label="Short code" required error={errors.short_code} hint="Starts every complaint ID, e.g. IUT-2026-000123">
        <input
          {...fieldAria("short_code", errors.short_code, true)}
          className={`${inputClass} font-mono uppercase`}
          maxLength={10}
          autoComplete="off"
          spellCheck={false}
        />
      </Field>
      <Field name="domains" label="Email domains" required error={errors.domains} hint="Separate with commas, e.g. iut-dhaka.edu">
        <input {...fieldAria("domains", errors.domains, true)} className={inputClass} autoComplete="off" spellCheck={false} />
      </Field>
      <p className="font-medium text-ink">First Institution Admin</p>
      <Field name="admin_full_name" label="Full name" required error={adminError("full_name")}>
        <input {...fieldAria("admin_full_name", adminError("full_name"))} className={inputClass} autoComplete="off" />
      </Field>
      <Field name="admin_username" label="Username" required error={adminError("username")}>
        <input
          {...fieldAria("admin_username", adminError("username"))}
          className={inputClass}
          autoComplete="off"
          autoCapitalize="none"
          spellCheck={false}
        />
      </Field>
      <Field name="admin_email" label="Email" required error={adminError("email")}>
        <input {...fieldAria("admin_email", adminError("email"))} type="email" className={inputClass} autoComplete="off" spellCheck={false} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onCancel}>Cancel</button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Creating…" : "Create and invite Admin"}
        </button>
      </div>
    </form>
  );
}

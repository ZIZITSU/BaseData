"use client";

import { useRouter } from "next/navigation";
import { useMemo, useState, type FormEvent } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { Badge } from "@/components/status-pill";
import { apiSend } from "@/lib/client-api";
import type { DutyWindow, EmergencyContact, EmergencyDirectory } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { card, inputClass, primaryButton, secondaryButton, textLink } from "@/lib/ui";

const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
const INSTITUTION_WIDE = "Institution-wide";

function dutyText(hours: EmergencyContact["duty_hours"]): string {
  if (hours === "24/7") return "24/7";
  return hours.map((w) => `${DAYS[w.day]} ${w.start}–${w.end}`).join(", ");
}

type Editing = { contact: EmergencyContact | null; departmentId: number | null };

export function Directory({ directory }: { directory: EmergencyDirectory }) {
  const [query, setQuery] = useState("");
  const [department, setDepartment] = useState("");
  const [editing, setEditing] = useState<Editing | null>(null);
  const canAdd = directory.can_manage_institution_wide || directory.manageable_departments.length > 0;

  // Groups in the order the database gives: institution-wide first, then
  // departments, on-duty contacts first within each (FR-EMC-05).
  const groups = useMemo(() => {
    const needle = query.trim().toLowerCase();
    const result = new Map<string, EmergencyContact[]>();
    for (const contact of directory.contacts) {
      const group = contact.department_name ?? INSTITUTION_WIDE;
      if (department && group !== department && group !== INSTITUTION_WIDE) continue;
      const text = `${contact.display_name} ${contact.designation} ${group}`.toLowerCase();
      if (needle && !text.includes(needle)) continue;
      result.set(group, [...(result.get(group) ?? []), contact]);
    }
    return [...result];
  }, [directory.contacts, query, department]);
  const departmentNames = [...new Set(directory.contacts.flatMap((c) => (c.department_name ? [c.department_name] : [])))];

  return (
    <>
      {directory.departments_without_contact.length > 0 ? (
        <p className="rounded-xl bg-pending-bg px-4 py-3 text-pending-fg">
          No emergency contact yet: {directory.departments_without_contact.map((d) => d.name).join(", ")}.
        </p>
      ) : null}
      <div className="flex flex-wrap gap-2">
        <label htmlFor="emergency-search" className="sr-only">
          Search contacts
        </label>
        <input
          id="emergency-search"
          type="search"
          value={query}
          onChange={(event) => setQuery(event.target.value)}
          placeholder="Search contacts…"
          className={`${inputClass} min-w-0 flex-1`}
        />
        <label htmlFor="emergency-department" className="sr-only">
          Department
        </label>
        <select
          id="emergency-department"
          value={department}
          onChange={(event) => setDepartment(event.target.value)}
          className={`${inputClass} w-auto`}
        >
          <option value="">All departments</option>
          {departmentNames.map((name) => (
            <option key={name}>{name}</option>
          ))}
        </select>
        {canAdd ? (
          <button
            type="button"
            className={primaryButton}
            onClick={() =>
              setEditing({
                contact: null,
                departmentId: directory.manageable_departments[0]?.department_id ?? null,
              })
            }
          >
            Add contact
          </button>
        ) : null}
      </div>

      {groups.length === 0 ? <p className="rounded-xl bg-subtle px-4 py-3">No contacts found.</p> : null}
      {groups.map(([group, contacts]) => (
        <section key={group} aria-label={group} className="flex flex-col gap-2">
          <div className="flex items-baseline justify-between gap-3">
            <h2 className="font-semibold text-ink">{group}</h2>
            {contacts[0].can_manage ? <ConfirmButton departmentId={contacts[0].department_id} /> : null}
          </div>
          <ul className="flex flex-col gap-2">
            {contacts.map((contact) => (
              <ContactCard key={contact.emergency_contact_id} contact={contact} onEdit={() => setEditing({ contact, departmentId: contact.department_id })} />
            ))}
          </ul>
        </section>
      ))}

      <Dialog open={editing !== null} title={editing?.contact ? "Edit contact" : "Add contact"} onClose={() => setEditing(null)}>
        {editing ? (
          <ContactForm
            key={editing.contact?.emergency_contact_id ?? "new"}
            editing={editing}
            directory={directory}
            onDone={() => setEditing(null)}
          />
        ) : null}
      </Dialog>
    </>
  );
}

function ContactCard({ contact, onEdit }: { contact: EmergencyContact; onEdit: () => void }) {
  const router = useRouter();
  const [copied, setCopied] = useState(false);
  const [deactivating, setDeactivating] = useState(false);

  // FR-EMC-10: the tap is logged; the phone's dialler places the call.
  function logCall() {
    void fetch(`/api/v1/emergency/contacts/${contact.emergency_contact_id}/call`, { method: "POST", keepalive: true });
  }

  async function copy() {
    await navigator.clipboard.writeText(contact.phone);
    setCopied(true);
  }

  async function deactivate(): Promise<string | null> {
    const result = await apiSend(`/emergency/contacts/${contact.emergency_contact_id}/deactivate`);
    if (!result.ok) return result.error.detail;
    setDeactivating(false);
    router.refresh();
    return null;
  }

  return (
    <li className={`${card} flex flex-col gap-2`}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <p className="font-semibold break-words text-ink">{contact.display_name}</p>
          <p className="text-sm text-muted">{contact.designation}</p>
        </div>
        <div className="flex flex-wrap gap-1.5">
          {contact.on_duty ? <Badge>On duty now</Badge> : null}
          {contact.is_primary ? <Badge>Primary</Badge> : null}
          {contact.is_stale ? <Badge>Not recently verified</Badge> : null}
        </div>
      </div>
      <p className="text-sm">
        <span className="font-mono">{contact.phone}</span>
        {contact.alt_phone ? (
          <>
            {" "}
            · alternate{" "}
            <a href={`tel:${contact.alt_phone}`} onClick={logCall} className={textLink}>
              {contact.alt_phone}
            </a>
          </>
        ) : null}
        <span className="text-muted"> · {dutyText(contact.duty_hours)}</span>
      </p>
      <div className="flex flex-wrap items-center gap-2">
        <a href={`tel:${contact.phone}`} onClick={logCall} className={`${primaryButton} py-1.5`}>
          Call
        </a>
        <button type="button" onClick={copy} className={`${secondaryButton} py-1.5`}>
          {copied ? "Copied" : "Copy number"}
        </button>
        {contact.can_manage ? (
          <>
            <button type="button" onClick={onEdit} className={`${secondaryButton} py-1.5`}>
              Edit
            </button>
            <button type="button" onClick={() => setDeactivating(true)} className={`${secondaryButton} py-1.5`}>
              Deactivate
            </button>
          </>
        ) : null}
      </div>
      <ConfirmDialog
        open={deactivating}
        title="Deactivate contact"
        message={`${contact.display_name} will no longer be shown in the directory.`}
        confirmLabel="Deactivate"
        onConfirm={deactivate}
        onClose={() => setDeactivating(false)}
      />
    </li>
  );
}

/** FR-EMC-09: Management confirms the department's contacts are right. */
function ConfirmButton({ departmentId }: { departmentId: number | null }) {
  const router = useRouter();
  const [done, setDone] = useState(false);

  async function confirm() {
    const result = await apiSend("/emergency/confirm", { department_id: departmentId });
    if (result.ok) {
      setDone(true);
      router.refresh();
    }
  }

  return (
    <button type="button" onClick={confirm} disabled={done} className={`${textLink} text-sm`}>
      {done ? "Confirmed" : "Confirm these are correct"}
    </button>
  );
}

function ContactForm({ editing, directory, onDone }: { editing: Editing; directory: EmergencyDirectory; onDone: () => void }) {
  const { contact } = editing;
  const { errors, pending, send } = useApiForm(onDone);
  const windows: DutyWindow[] = contact && contact.duty_hours !== "24/7" ? contact.duty_hours : [];
  const [allDay, setAllDay] = useState(!contact || contact.duty_hours === "24/7");
  const [official, setOfficial] = useState(contact?.is_official_number ?? true);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const text = (name: string) => String(form.get(name) ?? "").trim();
    const days = form.getAll("days").map(Number);
    const body = {
      display_name: text("display_name"),
      designation: text("designation"),
      phone: text("phone").replace(/[\s-]/g, ""),
      alt_phone: text("alt_phone").replace(/[\s-]/g, "") || null,
      duty_hours: allDay ? "24/7" : days.map((day) => ({ day, start: text("start"), end: text("end") })),
      is_primary: form.get("is_primary") === "on",
      is_official_number: official,
      consent_at: official ? null : text("consent_at") || null,
    };
    if (contact) send(`/emergency/contacts/${contact.emergency_contact_id}`, body, "PUT");
    else {
      const department = text("department_id");
      send("/emergency/contacts", { ...body, department_id: department ? Number(department) : null });
    }
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <FormAlert message={errors.form ?? errors.is_primary} />
      {contact ? null : (
        <Field name="department_id" label="Department">
          <select
            {...fieldAria("department_id")}
            defaultValue={editing.departmentId ?? ""}
            className={inputClass}
          >
            {directory.can_manage_institution_wide ? <option value="">Institution-wide number</option> : null}
            {directory.manageable_departments.map((d) => (
              <option key={d.department_id} value={d.department_id}>
                {d.name}
              </option>
            ))}
          </select>
        </Field>
      )}
      <Field name="display_name" label="Name" required error={errors.display_name}>
        <input {...fieldAria("display_name", errors.display_name)} defaultValue={contact?.display_name} maxLength={100} className={inputClass} />
      </Field>
      <Field name="designation" label="Designation" required error={errors.designation}>
        <input {...fieldAria("designation", errors.designation)} defaultValue={contact?.designation} maxLength={100} className={inputClass} />
      </Field>
      <Field name="phone" label="Phone" required hint="For example +8801XXXXXXXXX" error={errors.phone}>
        <input {...fieldAria("phone", errors.phone, true)} type="tel" defaultValue={contact?.phone} className={inputClass} />
      </Field>
      <Field name="alt_phone" label="Alternate phone" error={errors.alt_phone}>
        <input {...fieldAria("alt_phone", errors.alt_phone)} type="tel" defaultValue={contact?.alt_phone ?? ""} className={inputClass} />
      </Field>

      <fieldset className="flex flex-col gap-2">
        <legend className="font-medium text-ink">Duty hours</legend>
        <label className="flex items-center gap-2">
          <input type="checkbox" checked={allDay} onChange={(event) => setAllDay(event.target.checked)} />
          On duty 24/7
        </label>
        {allDay ? null : (
          <>
            <div className="flex flex-wrap gap-3">
              {DAYS.map((label, day) => (
                <label key={label} className="flex items-center gap-1.5">
                  <input type="checkbox" name="days" value={day} defaultChecked={windows.some((w) => w.day === day)} />
                  {label}
                </label>
              ))}
            </div>
            <div className="flex gap-3">
              <label className="flex flex-col gap-1 text-sm">
                From
                <input type="time" name="start" defaultValue={windows[0]?.start ?? "08:00"} className={inputClass} />
              </label>
              <label className="flex flex-col gap-1 text-sm">
                To
                <input type="time" name="end" defaultValue={windows[0]?.end ?? "17:00"} className={inputClass} />
              </label>
            </div>
          </>
        )}
        {errors.duty_hours ? (
          <p role="alert" className="text-sm text-danger">
            {errors.duty_hours}
          </p>
        ) : null}
      </fieldset>

      <label className="flex items-center gap-2">
        <input type="checkbox" name="is_primary" defaultChecked={contact?.is_primary ?? false} />
        Primary contact of the department
      </label>
      <label className="flex items-center gap-2">
        <input type="checkbox" checked={official} onChange={(event) => setOfficial(event.target.checked)} />
        Official duty number
      </label>
      {official ? null : (
        <Field name="consent_at" label="Date the staff member agreed to share this number" required error={errors.consent_at}>
          <input {...fieldAria("consent_at", errors.consent_at)} type="date" defaultValue={contact?.consent_at ?? ""} className={inputClass} />
        </Field>
      )}
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : "Save"}
        </button>
      </div>
    </form>
  );
}

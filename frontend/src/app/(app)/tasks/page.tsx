import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { Badge } from "@/components/status-pill";
import { apiGet, getCurrentUser } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { PRIORITY_LABELS, type WorkOrder } from "@/lib/types";
import { card, textLink } from "@/lib/ui";

import { TaskActions } from "./task-actions";

export const metadata: Metadata = { title: "My tasks · ClearIssue" };

// A worker's open work orders (S2-04, FR-RPT-05), most pressing first.
// Progress notes and photos are written on the complaint's page.
export default function TasksPage() {
  return (
    <>
      <h1 className="text-3xl font-bold tracking-tight text-ink">My tasks</h1>
      <Suspense fallback={<p className="text-muted">Loading your tasks…</p>}>
        <Tasks />
      </Suspense>
    </>
  );
}

async function Tasks() {
  const user = await getCurrentUser();
  if (user.role !== "WORKER") {
    return (
      <p className="rounded-md bg-subtle px-4 py-3">
        Tasks are for Worker accounts.{" "}
        <Link href="/" className={textLink}>
          Go home
        </Link>
      </p>
    );
  }
  const tasks = await apiGet<WorkOrder[]>("/tasks");
  if (tasks.length === 0) {
    return (
      <section className={`${card} flex flex-col gap-2`}>
        <h2 className="font-semibold text-ink">No open tasks</h2>
        <p className="text-muted">Work assigned to you by your department appears here.</p>
      </section>
    );
  }
  return (
    <ul className="flex flex-col gap-3">
      {tasks.map((task) => (
        <li key={task.work_order_id} className={`${card} flex flex-col gap-2`}>
          <div className="flex flex-wrap items-center gap-2">
            <span className="font-mono text-sm text-muted">{task.public_ref}</span>
            <span className="flex-1" />
            <Badge>{PRIORITY_LABELS[task.priority]}</Badge>
            <Badge>{task.status === "OPEN" ? "Not started" : "In progress"}</Badge>
          </div>
          <h2 className="min-w-0 font-semibold break-words text-ink">
            <Link href={`/complaints/${task.complaint_id}`} className={textLink}>
              {task.title}
            </Link>
          </h2>
          <p className="whitespace-pre-line break-words">{task.task_description}</p>
          <p className="text-sm text-muted">
            {task.location ? `${task.location} · ` : ""}
            Assigned {formatDateTime(task.assigned_at)}
            {task.due_at ? ` · Due ${formatDateTime(task.due_at)}` : ""}
          </p>
          <TaskActions task={task} />
        </li>
      ))}
    </ul>
  );
}

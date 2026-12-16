import type { Metadata } from "next";
import { Suspense } from "react";

import { apiGet } from "@/lib/api";
import type { EmergencyDirectory } from "@/lib/types";

import { Directory } from "./directory";

export const metadata: Metadata = { title: "Emergency contacts · ClearIssue" };

// FR-EMC-03..06: the emergency directory for every signed-in member. It adds
// to the national emergency number and does not replace it.
export default function EmergencyPage() {
  return (
    <>
      <h1 className="text-3xl font-bold tracking-tight text-ink">Emergency contacts</h1>
      <p className="rounded-md border border-danger px-4 py-3 text-danger">
        In danger to life, call the national emergency number{" "}
        <a href="tel:999" className="font-semibold underline underline-offset-4">
          999
        </a>
        .
      </p>
      <Suspense fallback={<p className="text-muted">Loading contacts…</p>}>
        <Contacts />
      </Suspense>
    </>
  );
}

async function Contacts() {
  return <Directory directory={await apiGet<EmergencyDirectory>("/emergency/contacts")} />;
}

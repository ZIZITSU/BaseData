import type { Metadata } from "next";

import { ReceiptForm } from "./receipt-form";

export const metadata: Metadata = { title: "Check a receipt · ClearIssue" };

// FR-AUD-06, UC-09: anyone holding a receipt checks, without signing in,
// that the original submission is unchanged. No complaint content is shown.
export default function CheckReceiptPage() {
  return (
    <>
      <h1 className="mb-1 text-center text-2xl font-bold tracking-tight text-ink">Check a receipt</h1>
      <p className="mb-6 text-center text-muted">
        Enter the complaint ID and receipt hash from your receipt email. We check that the complaint as first submitted
        has not been changed.
      </p>
      <ReceiptForm />
    </>
  );
}

import { Suspense } from "react";

import { ApiStatus } from "@/components/api-status";

// Sprint 0 placeholder. Sprint 1 replaces this with sign-in and the
// complainant's dashboard (docs/wireframes).
export default function Home() {
  return (
    <main className="mx-auto flex w-full max-w-xl flex-1 flex-col justify-center gap-6 px-6 py-16">
      <h1 translate="no" className="text-4xl font-bold text-balance text-ink">
        ClearIssue
      </h1>
      <p className="text-lg text-muted">
        Every complaint filed, tracked and closed, with a named person responsible at each step.
      </p>
      <Suspense fallback={<p className="text-muted">Checking the API…</p>}>
        <ApiStatus />
      </Suspense>
    </main>
  );
}

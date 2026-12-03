import { ConsoleShell } from "@/components/console-shell";

import { AdminNav } from "./admin-nav";

// Institution Admin console (S1-01): desktop first, side navigation.
export default function AdminLayout({ children }: LayoutProps<"/admin">) {
  return (
    <ConsoleShell title="Admin">
      <div className="mx-auto flex w-full max-w-7xl flex-1 gap-8 px-6 py-6">
        <AdminNav />
        <main id="main" className="flex min-w-0 flex-1 flex-col gap-5">{children}</main>
      </div>
    </ConsoleShell>
  );
}

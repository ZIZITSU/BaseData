import { ConsoleShell } from "@/components/console-shell";

// Reports (S4-02) for Management and the Institution Admin: desktop first.
export default function ReportsLayout({ children }: LayoutProps<"/reports">) {
  return (
    <ConsoleShell title="Reports">
      <main id="main" className="mx-auto flex w-full max-w-7xl flex-1 flex-col gap-6 px-6 py-6">
        {children}
      </main>
    </ConsoleShell>
  );
}

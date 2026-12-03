import { ConsoleShell } from "@/components/console-shell";

// Complaint Authority console (S2-01): desktop first.
export default function ReviewLayout({ children }: LayoutProps<"/review">) {
  return (
    <ConsoleShell title="Review">
      <main id="main" className="mx-auto flex w-full max-w-7xl flex-1 flex-col gap-5 px-6 py-6">
        {children}
      </main>
    </ConsoleShell>
  );
}

import { ConsoleShell } from "@/components/console-shell";

// Management console (S2-03): desktop first.
export default function ManageLayout({ children }: LayoutProps<"/manage">) {
  return (
    <ConsoleShell title="Management">
      <main id="main" className="mx-auto flex w-full max-w-7xl flex-1 flex-col gap-5 px-6 py-6">
        {children}
      </main>
    </ConsoleShell>
  );
}

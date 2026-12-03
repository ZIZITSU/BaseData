import { ConsoleShell } from "@/components/console-shell";

// Platform Operator console (FR-TEN-01..03): institutions only, never
// complaint content.
export default function PlatformLayout({ children }: LayoutProps<"/platform">) {
  return (
    <ConsoleShell title="Platform">
      <main id="main" className="mx-auto flex w-full max-w-7xl flex-1 flex-col gap-5 px-6 py-6">{children}</main>
    </ConsoleShell>
  );
}

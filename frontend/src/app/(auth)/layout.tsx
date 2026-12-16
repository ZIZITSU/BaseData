import { BrandMark } from "@/components/top-bar";

// Sign-in, sign-up and account-link screens: one white card on the grey
// page (mobile first).
export default function AuthLayout({ children }: LayoutProps<"/">) {
  return (
    <main id="main" className="mx-auto flex w-full max-w-md flex-1 flex-col px-4 py-10 sm:py-16">
      <p translate="no" className="mb-6 flex items-center justify-center gap-2 text-3xl font-bold text-ink">
        <BrandMark size="size-10" />
        clearissue
      </p>
      <div className="flex flex-col rounded-md border border-line bg-canvas p-6 sm:p-8">{children}</div>
    </main>
  );
}

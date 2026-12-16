import { BrandMark } from "@/components/top-bar";

// Sign-in, sign-up and account-link screens: one calm centred column on
// white (mobile first).
export default function AuthLayout({ children }: LayoutProps<"/">) {
  return (
    <main id="main" className="mx-auto flex w-full max-w-sm flex-1 flex-col px-5 py-12 sm:py-20">
      <p
        translate="no"
        className="mb-8 flex items-center justify-center gap-2 text-lg font-semibold tracking-tight text-ink"
      >
        <BrandMark size="size-7" />
        ClearIssue
      </p>
      <div className="flex flex-col motion-safe:animate-rise">{children}</div>
    </main>
  );
}

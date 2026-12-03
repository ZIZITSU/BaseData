// Sign-in, sign-up and account-link screens: one centred column (mobile first).
export default function AuthLayout({ children }: LayoutProps<"/">) {
  return (
    <main id="main" className="mx-auto flex w-full max-w-md flex-1 flex-col px-6 py-12">
      <p translate="no" className="mb-8 text-center text-3xl font-bold text-ink">
        ClearIssue
      </p>
      {children}
    </main>
  );
}

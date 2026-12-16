import Link from "next/link";

import { NotificationBell } from "@/components/notification-bell";
import { getCurrentUser } from "@/lib/api";
import { primaryButton } from "@/lib/ui";

// Right side of the top bar: "New complaint" for complainants, the bell,
// and the signed-in user, who links to the profile. Reads the session, so
// the layout renders it inside <Suspense>.
export async function UserMenu() {
  const user = await getCurrentUser();
  return (
    <>
      {user.role === "COMPLAINANT" ? (
        <Link href="/complaints/new" className={`${primaryButton} px-4 py-1.5 text-sm max-sm:hidden`}>
          <span aria-hidden="true">+</span> New complaint
        </Link>
      ) : null}
      <NotificationBell />
      <Link
        href="/profile"
        className="flex items-center gap-2 rounded-md px-1.5 py-1 hover:bg-subtle focus-visible:outline-2 focus-visible:outline-brand"
      >
        <span
          aria-hidden="true"
          className="flex size-7 items-center justify-center rounded-full bg-brand text-sm font-bold text-canvas"
        >
          {user.full_name.charAt(0)}
        </span>
        <span className="hidden max-w-32 truncate text-sm font-medium text-ink lg:inline">{user.full_name}</span>
        <span className="sr-only lg:hidden">Profile of {user.full_name}</span>
      </Link>
    </>
  );
}

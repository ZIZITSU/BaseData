import { NextResponse, type NextRequest } from "next/server";

// Optimistic check only: a visitor without a session cookie is sent to the
// sign-in page instead of a page that would fail. Whether the session is
// valid, and what the user may see, is decided by the API on every request.
const PUBLIC_PATHS = ["/sign-in", "/sign-up", "/verify", "/forgot-password", "/set-password", "/check-receipt"];

export function proxy(request: NextRequest) {
  const { pathname, search } = request.nextUrl;
  const isPublic = PUBLIC_PATHS.some((path) => pathname === path || pathname.startsWith(`${path}/`));
  if (isPublic || request.cookies.has("clearissue_session")) return NextResponse.next();

  const signIn = new URL("/sign-in", request.url);
  if (pathname !== "/") signIn.searchParams.set("next", pathname + search);
  return NextResponse.redirect(signIn);
}

export const config = {
  // Not /api (the API checks itself, and proxy would buffer uploads), not
  // Next.js assets, not files such as favicon.ico.
  matcher: ["/((?!api|_next/static|_next/image|.*\\.[a-z0-9]+$).*)"],
};

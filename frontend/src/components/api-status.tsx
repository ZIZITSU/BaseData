const apiUrl = process.env.API_INTERNAL_URL ?? "http://localhost:8000";

type Health = { status: string; schema_version: string | null };

// Server component: asks FastAPI for /api/v1/health on every request.
// Shows that web -> api -> database are wired together.
export async function ApiStatus() {
  let health: Health | null = null;
  try {
    const response = await fetch(`${apiUrl}/api/v1/health`, { cache: "no-store" });
    if (response.ok) health = (await response.json()) as Health;
  } catch {
    // Network error: the API is not running. Shown below.
  }

  if (!health) {
    return (
      <p role="status" className="text-danger">
        The API is not reachable. Start it with <code>make up</code>.
      </p>
    );
  }

  return (
    <p role="status" className="text-body">
      API connected. Database schema at <code>{health.schema_version ?? "none"}</code>.
    </p>
  );
}

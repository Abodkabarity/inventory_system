type Work = { release_id: string; apk_storage_path: string };

export async function handle(
  request: Request,
  transport: typeof fetch = fetch,
  origin = Deno.env.get("SUPABASE_URL")!,
  serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
): Promise<Response> {
  if (request.method !== "POST") return new Response(null, { status: 405 });
  const token = request.headers.get("x-worker-token");
  if (!token || token.length < 60) return new Response(null, { status: 401 });
  const headers = {
    apikey: serviceKey,
    Authorization: `Bearer ${serviceKey}`,
    "Content-Type": "application/json",
  };
  async function work(deleted: string | null = null): Promise<Work[]> {
    const response = await transport(
      `${origin}/rest/v1/rpc/app_update_cleanup_work`,
      {
        method: "POST",
        headers,
        body: JSON.stringify({ p_token: token, p_deleted: deleted }),
        signal: AbortSignal.timeout(15000),
      },
    );
    if (!response.ok) {
      throw new Error(
        `Cleanup authorization or receipt failed (${response.status})`,
      );
    }
    return await response.json();
  }
  try {
    const candidates = await work();
    let removed = 0;
    for (const candidate of candidates) {
      // Only database-selected, permanently retired APKs in this bucket.
      if (
        !/^[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+\/\d+\/[a-f0-9]{64}\.apk$/
          .test(candidate.apk_storage_path)
      ) {
        throw new Error("Unexpected APK path");
      }
      const response = await transport(
        `${origin}/storage/v1/object/app-updates`,
        {
          method: "DELETE",
          headers,
          body: JSON.stringify({ prefixes: [candidate.apk_storage_path] }),
          signal: AbortSignal.timeout(30000),
        },
      );
      if (!response.ok) {
        throw new Error(`Storage removal failed (${response.status})`);
      }
      await work(candidate.release_id);
      removed++;
    }
    return Response.json({ removed });
  } catch {
    // Pending entries survive interruption and are retried by the server schedule.
    return Response.json({
      error: "Cleanup incomplete. Pending files will be retried.",
    }, { status: 503 });
  }
}

if (import.meta.main) Deno.serve((request) => handle(request));

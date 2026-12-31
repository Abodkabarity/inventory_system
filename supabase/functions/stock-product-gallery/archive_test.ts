import { ImageArchive, resolveArchived } from "./archive.ts";
import { mayReadImage, mayUploadImage } from "./permissions.ts";
function assert(v: unknown) {
  if (!v) throw Error("Assertion failed");
}
Deno.test("view remains read-only and inactive/unrelated roles cannot access images", () => {
  assert(mayReadImage("view", true) && !mayUploadImage("view", true));
  assert(mayReadImage("inventory", true) && mayUploadImage("inventory", true));
  for (
    const role of [
      "branch",
      "store",
      "purchase",
      "category",
      "zone_manager",
      "",
    ]
  ) {
    assert(!mayReadImage(role, true) && !mayUploadImage(role, true));
  }
  assert(
    !mayReadImage("inventory", false) && !mayUploadImage("inventory", false),
  );
});
Deno.test("archive hit returns all saved URLs without touching the website", async () => {
  const archive = {
    snapshot: () =>
      Promise.resolve({ known: true, images: ["saved-1", "saved-2"] }),
  } as unknown as ImageArchive;
  const result = await resolveArchived("A", archive, () => {
    throw Error("No writes");
  }, () => {
    throw Error("No source lookup");
  });
  assert(result.source === "archive" && result.images.length === 2);
});
Deno.test("website fallback returns all images immediately and schedules durable storage", async () => {
  let release!: () => void;
  const saved = new Promise<void>((r) => release = r);
  let task: Promise<unknown> | undefined;
  let code = "";
  const archive = {
    snapshot: () => Promise.resolve({ known: false, images: [] }),
    saveWebsite: (sku: string, images: string[], page: string) => {
      code = sku;
      assert(images.length === 2 && page === "source");
      return saved;
    },
  } as unknown as ImageArchive;
  const result = await resolveArchived(
    "A",
    archive,
    (p) => task = p,
    () => Promise.resolve({ page: "source", images: ["one", "two"] }),
  );
  assert(result.source === "website" && code === "A" && task === saved);
  release();
  await task;
});
Deno.test("no matches remain a distinct missing result", async () => {
  const archive = {
    snapshot: () => Promise.resolve({ known: false, images: [] }),
  } as unknown as ImageArchive;
  const r = await resolveArchived("A", archive, () => {
    throw Error("No upload");
  }, () => Promise.resolve({ page: null, images: [] }));
  assert(r.status === "not_found" && r.images.length === 0);
});
Deno.test("manual uploads validate bytes before storage and never overwrite originals", async () => {
  const requests: { url: string; init?: RequestInit }[] = [];
  const fetcher = ((url: string, init?: RequestInit) => {
    requests.push({ url, init });
    return Promise.resolve(new Response(null, { status: 204 }));
  }) as typeof fetch;
  const archive = new ImageArchive("https://test.invalid", "service", fetcher);
  let rejected = false;
  try {
    await archive.save(
      "A",
      new TextEncoder().encode("<svg>"),
      "",
      "",
      "user",
      0,
    );
  } catch {
    rejected = true;
  }
  assert(rejected && requests.length === 0);
  await archive.save(
    "A",
    new Uint8Array([255, 216, 255, 0]),
    "",
    "",
    "user",
    0,
  );
  assert(requests.length === 2);
  assert(
    (requests[0].init!.headers as Record<string, string>)["x-upsert"] ===
      "false",
  );
  const row = JSON.parse(requests[1].init!.body as string);
  assert(requests[1].url.endsWith("/rpc/edit_stock_gallery"));
  assert(row.p_sku === "A" && row.p_action === "add" && row.p_actor === "user");
  assert(
    row.p_upload.object_path.startsWith("A/") &&
      row.p_upload.sha256.length === 64,
  );
});
Deno.test("failed storage upload must not create a database record", async () => {
  let calls = 0;
  const fetcher = (() => {
    calls++;
    return Promise.resolve(Response.json({ error: "denied" }, { status: 500 }));
  }) as typeof fetch;
  let rejected = false;
  try {
    await new ImageArchive("https://test.invalid", "service", fetcher).save(
      "A",
      new Uint8Array([255, 216, 255, 0]),
      "",
      "",
      "user",
      0,
    );
  } catch {
    rejected = true;
  }
  assert(rejected && calls === 1);
});

Deno.test("PostgREST minimal inserts may return 201 with an empty body", async () => {
  const client = new ImageArchive(
    "https://test.invalid",
    "service",
    (() =>
      Promise.resolve(new Response(null, { status: 201 }))) as typeof fetch,
  );
  assert(
    await client.request("/rest/v1/stock_product_images", "POST", {}) === null,
  );
});

Deno.test("empty managed gallery never falls back to website or signs a removed photo", async () => {
  const archive = new ImageArchive(
    "https://test.invalid",
    "key",
    (async (url: string) => {
      assert(url.includes("/rest/v1/stock_product_images?"));
      return Response.json([{ object_path: "A/a.jpg", removed_at: "today" }]);
    }) as typeof fetch,
  );
  const result = await resolveArchived("A", archive, () => {
    throw Error("unexpected import");
  }, () => {
    throw Error("unexpected lookup");
  });
  assert(result.status === "not_found" && !result.images.length);
});
Deno.test("signed results respect the primary and exclude deleted files", async () => {
  const archive = new ImageArchive(
    "https://test.invalid",
    "key",
    (async (url: string, init: RequestInit) => {
      if (url.includes("/rest/v1/")) {
        return Response.json([{ object_path: "A/c.jpg" }, {
          object_path: "A/b.jpg",
          removed_at: "today",
        }, { object_path: "A/a.jpg" }]);
      }
      assert(
        JSON.parse(init.body as string).paths.join(",") === "A/c.jpg,A/a.jpg",
      );
      return Response.json([{
        signedURL: "/object/sign/stock-product-images/A/a.jpg?token=1",
      }, { signedURL: "/object/sign/stock-product-images/A/c.jpg?token=1" }]);
    }) as typeof fetch,
  );
  const result = await archive.snapshot("A");
  assert(
    result.known && result.images.length === 2 &&
      result.images[0].includes("/c.jpg"),
  );
});
Deno.test("replace never publishes an intermediate append", async () => {
  const calls: string[] = [];
  const archive = new ImageArchive(
    "https://test.invalid",
    "key",
    (async (url: string, init: RequestInit) => {
      calls.push(url);
      if (calls.length === 1) {
        return Response.json({ statusCode: "409" }, {
          status: 409,
        });
      }
      const data = JSON.parse(init.body as string);
      assert(
        data.p_action === "replace" && data.p_target === "B" &&
          data.p_expected[0] === "A",
      );
      return Response.json("ok");
    }) as typeof fetch,
  );
  assert(
    await archive.save(
      "A",
      new Uint8Array([255, 216, 255, 0]),
      "",
      "",
      "user",
      100000,
      { target: "B", expected: ["A", "B"] },
    ) === "ok",
  );
  assert(calls.length === 2);
});

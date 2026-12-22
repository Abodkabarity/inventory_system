import { handle } from "./index.ts";
const token = "x".repeat(72);
const origin = "https://test.invalid";
const apk = "com.alainpharmacy.mobile_order_picking/1/" + "a".repeat(64) +
  ".apk";
function expect(value: unknown, message: string) {
  if (!value) throw new Error(message);
}
function request() {
  return new Request(origin, {
    method: "POST",
    headers: { "x-worker-token": token },
  });
}

Deno.test("unauthorized requests never reach storage", async () => {
  let called = false;
  const response = await handle(
    new Request(origin, { method: "POST" }),
    (() => {
      called = true;
      throw new Error();
    }) as typeof fetch,
    origin,
    "key",
  );
  expect(response.status === 401 && !called, "Missing token was accepted");
});
Deno.test("invalid worker token cannot remove files", async () => {
  let calls = 0;
  const response = await handle(
    request(),
    (async (url) => {
      calls++;
      expect(
        String(url).endsWith("/app_update_cleanup_work"),
        "Unauthorized storage call",
      );
      return new Response(null, { status: 403 });
    }) as typeof fetch,
    origin,
    "key",
  );
  expect(
    response.status === 503 && calls === 1,
    "Invalid token reached storage",
  );
});
Deno.test("successful removal targets exact APK before acknowledging", async () => {
  const calls: string[] = [];
  const response = await handle(
    request(),
    (async (url, options) => {
      calls.push(String(url));
      const body = JSON.parse(options!.body as string);
      if (calls.length === 1) {
        return Response.json([{
          release_id: "one",
          apk_storage_path: apk,
        }]);
      }
      if (calls.length === 2) {
        expect(
          options!.method === "DELETE" && body.prefixes.length === 1 &&
            body.prefixes[0] === apk,
          "Wrong deletion scope",
        );
        return Response.json([]);
      }
      expect(body.p_deleted === "one", "Wrong cleanup receipt");
      return Response.json([]);
    }) as typeof fetch,
    origin,
    "key",
  );
  expect(
    response.status === 200 && calls.length === 3,
    "Cleanup did not complete",
  );
});
Deno.test("failed Storage deletion stays pending for retry", async () => {
  let calls = 0;
  const response = await handle(
    request(),
    (async () => {
      calls++;
      if (calls === 1) {
        return Response.json([{
          release_id: "one",
          apk_storage_path: apk,
        }]);
      }
      return new Response(null, { status: 503 });
    }) as typeof fetch,
    origin,
    "key",
  );
  expect(
    response.status === 503 && calls === 2,
    "Failed deletion was acknowledged",
  );
});
Deno.test("interrupted receipt retries the same missing object safely", async () => {
  let calls = 0;
  const response = await handle(
    request(),
    (async () => {
      calls++;
      if (calls === 1) {
        return Response.json([{
          release_id: "one",
          apk_storage_path: apk,
        }]);
      }
      if (calls === 2) return Response.json([]);
      throw new Error("Network interruption");
    }) as typeof fetch,
    origin,
    "key",
  );
  expect(
    response.status === 503 && calls === 3,
    "Interrupted receipt reported success",
  );
});
Deno.test("unexpected paths cannot delete other bucket contents", async () => {
  let calls = 0;
  const response = await handle(
    request(),
    (async () => {
      calls++;
      return Response.json([{
        release_id: "one",
        apk_storage_path: "other-app/file.apk",
      }]);
    }) as typeof fetch,
    origin,
    "key",
  );
  expect(response.status === 503 && calls === 1, "Unsafe path reached storage");
});
Deno.test("empty queue requires no Storage request", async () => {
  let calls = 0;
  const response = await handle(
    request(),
    (async () => {
      calls++;
      return Response.json([]);
    }) as typeof fetch,
    origin,
    "key",
  );
  expect(response.status === 200 && calls === 1, "Empty queue touched storage");
});

Deno.test("different applications retain independent exact deletion paths", async () => {
  const paths = [
    "org.example.second_app/2/" + "b".repeat(64) + ".apk",
    "com.vendor.third/100/" + "c".repeat(64) + ".apk",
  ];
  const removed: string[] = [];
  let first = true;
  const response = await handle(
    request(),
    (async (url, options) => {
      if (first) {
        first = false;
        return Response.json(
          paths.map((path, index) => ({
            release_id: String(index),
            apk_storage_path: path,
          })),
        );
      }
      if (String(url).endsWith("/object/app-updates")) {
        removed.push(...JSON.parse(options!.body as string).prefixes);
      }
      return Response.json([]);
    }) as typeof fetch,
    origin,
    "key",
  );
  expect(
    response.status === 200 &&
      JSON.stringify(paths) === JSON.stringify(removed),
    "Application folders were mixed",
  );
});
Deno.test("path traversal and folder wildcards are rejected", async () => {
  for (
    const path of [
      "../com.example.app/1/" + "a".repeat(64) + ".apk",
      "com.example.app/",
      "com.example.app/1/../file.apk",
    ]
  ) {
    let calls = 0;
    const response = await handle(
      request(),
      (async () => {
        calls++;
        return Response.json([{ release_id: "bad", apk_storage_path: path }]);
      }) as typeof fetch,
      origin,
      "key",
    );
    expect(response.status === 503 && calls === 1, "Unsafe folder was removed");
  }
});

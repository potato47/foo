// An example of a plugin for Foo. It needs Bun, but no other dependencies.
import { timingSafeEqual } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";

// Foo decides the port, the secret and where the plugin may keep its files.
const { PORT, FOO_PLUGIN_SECRET: secret, FOO_PLUGIN_DATA: data } = process.env;
if (!PORT || !secret || !data) {
  console.error("Start this from Foo.");
  process.exit(1);
}

const file = `${data}/count.json`;
let count = 0;
try {
  count = JSON.parse(readFileSync(file, "utf8")).count;
} catch {
  // Nothing has been counted yet.
}

// Any program and any website can send requests to a local port. Only those of
// Foo contain the secret.
const expected = Buffer.from(secret);
function isFromFoo(request: Request): boolean {
  const cookies = new Bun.CookieMap(request.headers.get("cookie") ?? "");
  const given = Buffer.from(cookies.get("foo_secret") ?? "");
  return given.length === expected.length && timingSafeEqual(given, expected);
}

const interfaces: Record<string, (body: { by?: unknown }) => { count: number }> = {
  "/api/get": () => ({ count }),
  "/api/add": ({ by = 1 }) => {
    if (typeof by !== "number" || !Number.isInteger(by)) throw new RangeError("by must be an integer");
    count += by;
    writeFileSync(file, JSON.stringify({ count }));
    return { count };
  },
};

const server = Bun.serve({
  // Only this Mac can reach it.
  hostname: "127.0.0.1",
  port: Number(PORT),
  async fetch(request) {
    if (!isFromFoo(request)) return new Response("Open this page in Foo.", { status: 403 });
    const { pathname } = new URL(request.url);
    if (request.method === "GET" && pathname === "/") return new Response(Bun.file(`${import.meta.dir}/index.html`));
    const run = request.method === "POST" && interfaces[pathname];
    if (!run) return new Response("Not found", { status: 404 });
    try {
      return Response.json(run(JSON.parse((await request.text()) || "{}")));
    } catch (error) {
      // The status 4xx tells Foo that the caller is wrong, not the plugin.
      return new Response(error instanceof Error ? error.message : String(error), { status: 400 });
    }
  },
});

console.log(`Listening on ${server.port}`);
process.on("SIGTERM", () => process.exit(0));

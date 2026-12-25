// An example of a plugin that uses the AI models of Foo. It needs Bun, but no other dependencies.

// "permissions" in plugin.json adds FOO_CLI, the path of `foo`, and FOO_TOKEN, which `foo` reads itself.
const { PORT, FOO_PLUGIN_SECRET: secret, FOO_CLI: foo } = process.env;
if (!PORT || !secret || !foo) {
  console.error("Start this from Foo.");
  process.exit(1);
}

/** Runs `foo ai ask`. The question goes to standard input, because every program can see the arguments. */
const ask = (question: string, signal: AbortSignal) =>
  Bun.spawn([foo, "ai", "ask", "-"], {
    stdin: new Blob([question]),
    stdout: "pipe",
    stderr: "pipe",
    // Ends the request to the model when the caller leaves.
    signal,
  });

/** The page shows the text while it arrives, and then what went wrong. */
async function* answer(child: ReturnType<typeof ask>) {
  yield* child.stdout;
  if ((await child.exited) !== 0) yield await child.stderr.bytes();
}

const server = Bun.serve({
  // Only this Mac can reach it.
  hostname: "127.0.0.1",
  port: Number(PORT),
  // A model may think for a long time before it writes something.
  idleTimeout: 0,
  async fetch(request) {
    const cookies = new Bun.CookieMap(request.headers.get("cookie") ?? "");
    if (cookies.get("foo_secret") !== secret) return new Response("Open this page in Foo.", { status: 403 });
    const { pathname } = new URL(request.url);
    if (request.method === "GET" && pathname === "/") return new Response(Bun.file(`${import.meta.dir}/index.html`));
    if (request.method !== "POST" || !["/api/ask", "/api/stream"].includes(pathname)) {
      return new Response("Not found", { status: 404 });
    }

    const body = (await request.json().catch(() => null)) as { question?: unknown } | null;
    const question = body?.question;
    if (typeof question !== "string" || !question.trim()) {
      return new Response("question must be a string", { status: 400 });
    }
    const child = ask(question, request.signal);
    if (pathname === "/api/stream") {
      return new Response(answer(child), { headers: { "Content-Type": "text/plain; charset=utf-8" } });
    }
    const [text, problem, status] = await Promise.all([child.stdout.text(), child.stderr.text(), child.exited]);
    return status === 0 ? Response.json({ answer: text.trimEnd() }) : new Response(problem, { status: 500 });
  },
});

console.log(`Listening on ${server.port}`);
process.on("SIGTERM", () => process.exit(0));

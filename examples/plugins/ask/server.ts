// An example of a plugin that uses the AI models of Foo. It needs Bun, but no other dependencies.

// "permissions" in plugin.json adds FOO_URL and FOO_TOKEN.
const { PORT, FOO_PLUGIN_SECRET: secret, FOO_URL, FOO_TOKEN } = process.env;
if (!PORT || !secret || !FOO_URL || !FOO_TOKEN) {
  console.error("Start this from Foo.");
  process.exit(1);
}

/** Without a model, Foo uses the one that the user has chosen. */
interface Question {
  question: string;
  model?: string;
}

/** `foo plugin guide` describes all addresses. Aborting the request also ends the one to the model. */
async function foo(path: string, { question, model }: Question, signal: AbortSignal) {
  const response = await fetch(FOO_URL + path, {
    method: "POST",
    headers: { Authorization: `Bearer ${FOO_TOKEN}` },
    body: JSON.stringify({ model, context: { messages: [{ role: "user", content: question }] } }),
    signal,
  });
  if (response.ok) return response;
  const { error } = (await response.json()) as { error: { message: string } };
  throw new Error(error.message);
}

async function complete(question: Question, signal: AbortSignal) {
  const { content } = (await (await foo("/ai/complete", question, signal)).json()) as {
    content: { type: string; text?: string }[];
  };
  return content.map((part) => (part.type === "text" ? part.text : "")).join("");
}

/** The page shows the text while it arrives, and then what went wrong. */
async function* stream(question: Question, signal: AbortSignal) {
  try {
    const response = await foo("/ai/stream", question, signal);
    let rest = "";
    for await (const part of response.body!.pipeThrough(new TextDecoderStream())) {
      const lines = (rest + part).split("\n");
      rest = lines.pop()!;
      for (const line of lines) {
        const event = JSON.parse(line) as { type?: string; delta?: string; error?: { message?: string } };
        if (event.type === "text_delta") yield event.delta!;
        // Foo ends with this line when the request has failed.
        if (!event.type && event.error) throw new Error(event.error.message);
      }
    }
  } catch (error) {
    yield `\n${(error as Error).message}`;
  }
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

    const { question, model } = ((await request.json().catch(() => null)) ?? {}) as Record<string, unknown>;
    if (typeof question !== "string" || !question.trim()) {
      return new Response("question must be a string", { status: 400 });
    }
    if (model !== undefined && typeof model !== "string") return new Response("model must be a string", { status: 400 });
    if (pathname === "/api/stream") {
      return new Response(stream({ question, model }, request.signal), {
        headers: { "Content-Type": "text/plain; charset=utf-8" },
      });
    }
    try {
      return Response.json({ answer: await complete({ question, model }, request.signal) });
    } catch (error) {
      return new Response((error as Error).message, { status: 500 });
    }
  },
});

console.log(`Listening on ${server.port}`);
process.on("SIGTERM", () => process.exit(0));

// An example of a plugin for Foo with a server of its own, which asks an AI model.
//
// A page from a file could use `foo.ai.stream` itself. A server is for programs
// that have one already, or that need WebSockets.
import { foo } from "foo";

/** Without a model, Foo uses the one that the user has chosen. */
interface Question {
  question: string;
  model?: string;
}

const request = ({ question, model }: Question) => ({
  model,
  context: { messages: [{ role: "user", content: question }] },
});

/** The page shows the text while it arrives, and then what went wrong. */
async function* stream(question: Question, signal: AbortSignal) {
  try {
    for await (const event of foo.ai.stream(request(question), { signal })) {
      if (event.type === "text_delta") yield event.delta;
    }
  } catch (error) {
    yield `\n${(error as Error).message}`;
  }
}

await foo.serve({
  async fetch(request) {
    const { pathname } = new URL(request.url);
    if (pathname === "/")
      return new Response(Bun.file(`${import.meta.dir}/index.html`));
    if (request.method !== "POST" || pathname !== "/stream")
      return new Response("Not found", { status: 404 });
    // The user may close the window before the answer is complete.
    return new Response(
      stream((await request.json()) as Question, request.signal),
      {
        headers: { "Content-Type": "text/plain; charset=utf-8" },
      },
    );
  },
});

foo.command({
  id: "open",
  title: "提问",
  inPanel: true,
  run: () => foo.window({ id: "main", path: "/", width: 560, height: 480 }),
});

foo.interface({
  name: "ask",
  description: "向 AI 模型提问",
  arguments: {
    question: { type: "string", required: true, description: "问题" },
    model: {
      type: "string",
      description: "模型，见 foo ai models。省略时使用 Foo 中的默认模型",
    },
  },
  async run({ question, model }, { signal }) {
    if (!question.trim()) throw new foo.Invalid("question 不能为空");
    // Ends together with the call.
    const { content } = await foo.ai.complete(request({ question, model }), {
      signal,
    });
    return {
      answer: content
        .map((part) => (part.type === "text" ? part.text : ""))
        .join(""),
    };
  },
});

await foo.ready();

/**
 * A server with an API like that of OpenAI that needs no model. scripts/e2e.sh uses it.
 *
 *   bun sidecar/test/server.ts [port] [log]
 *
 * Fails when the message is "too long" or "overloaded". Writes "closed" to the log when a client leaves before the answer is complete.
 */
import { appendFileSync } from "node:fs";

const [port = "28711", log] = process.argv.slice(2);

const chunk = (
  delta: object,
  finish_reason: string | null = null,
  usage?: object,
) =>
  `data: ${JSON.stringify({ id: "e2e", object: "chat.completion.chunk", choices: [{ index: 0, delta, finish_reason }], usage })}\n\n`;

Bun.serve({
  hostname: "127.0.0.1",
  port: Number(port),
  idleTimeout: 60,
  async fetch(request) {
    const { messages, tools } = (await request.json()) as {
      messages: any[];
      tools?: any[];
    };
    const { role, content } = messages.at(-1);
    const parts: any[] =
      typeof content === "string" ? [{ type: "text", text: content }] : content;
    const text = parts
      .flatMap((part) => (part.type === "text" ? [part.text] : []))
      .join("|");
    const images = parts.filter((part) => part.type === "image_url").length;
    request.signal.addEventListener(
      "abort",
      () => log && appendFileSync(log, "closed\n"),
    );

    // What vLLM and OpenAI write.
    const failure = {
      "too long": "This model's maximum context length is 8192 tokens.",
      overloaded: "The server is overloaded.",
    }[text];
    if (failure)
      return Response.json({ error: { message: failure } }, { status: 400 });

    async function* answer() {
      if (tools && role === "user") {
        const call = {
          index: 0,
          id: "call_1",
          type: "function",
          function: { name: tools[0].function.name, arguments: "{}" },
        };
        yield chunk({ tool_calls: [call] });
        yield chunk({}, "tool_calls");
      } else {
        yield chunk({ content: `${role}: ` });
        if (text === "slow") await Bun.sleep(30_000);
        yield chunk({ content: `${text} (${images} images)` });
        yield chunk({}, "stop", {
          prompt_tokens: 3,
          completion_tokens: 5,
          total_tokens: 8,
          prompt_tokens_details: { cached_tokens: 2 },
        });
      }
      yield "data: [DONE]\n\n";
    }
    return new Response(answer() as any, {
      headers: { "Content-Type": "text/event-stream" },
    });
  },
});

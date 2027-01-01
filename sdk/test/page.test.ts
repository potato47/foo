import { afterAll, expect, test } from "bun:test";
import { join } from "node:path";
import type { Page } from "foo";

// In the place of `PluginSite`.
const server = Bun.serve({
  port: 0,
  async fetch(request) {
    if (request.headers.get("authorization") !== "Bearer token")
      return new Response(null, { status: 401 });
    const body = (await request.json()) as any;
    const { pathname } = new URL(request.url);
    if (pathname === "/_foo/invoke") return Response.json({ invoked: body });
    if (pathname === "/_foo/v1/ui/input")
      return Response.json({ text: body.message });
    if (pathname !== "/_foo/v1/ai/stream")
      return Response.json(
        { error: { code: "notAllowed", message: "No" } },
        { status: 403 },
      );
    const lines = [
      '{"type":"text_delta","delta":"a"}\n{"type":"text_del',
      'ta","delta":"b"}\n',
    ];
    if (body.fails)
      lines.push(
        '{"error":{"code":"failed","message":"Busy","reason":"temporary"}}\n',
      );
    return new Response(
      new ReadableStream({
        start(controller) {
          for (const line of lines)
            controller.enqueue(new TextEncoder().encode(line));
          controller.close();
        },
      }),
    );
  },
});
afterAll(() => server.stop(true));

const build = await Bun.build({
  entrypoints: [join(import.meta.dir, "../src/page.ts")],
  target: "browser",
  format: "iife",
});
const page = {} as { foo: Page };
const events = new EventTarget();
new Function(
  "FOO_PAGE",
  "globalThis",
  "addEventListener",
  await build.outputs[0]!.text(),
)(
  { url: `http://127.0.0.1:${server.port}`, token: "token" },
  page,
  events.addEventListener.bind(events),
);
const { foo } = page;

test("invokes the program and hears from it", async () => {
  expect(await foo.invoke<object>("greet", { name: "Ann" })).toEqual({
    invoked: { name: "greet", arguments: { name: "Ann" } },
  });
  const heard: unknown[] = [];
  const send = (data: unknown) =>
    events.dispatchEvent(
      new CustomEvent("foo:message", { detail: { name: "count", data } }),
    );
  const registration = foo.on("count", (data) => heard.push(data));
  send(1);
  registration.remove();
  send(2);
  expect(heard).toEqual([1]);
});

test("uses the commands of Foo", async () => {
  expect(await foo.ui.input({ message: "Name" })).toEqual({ text: "Name" });
  await expect(foo.app.panel()).rejects.toMatchObject({
    code: "notAllowed",
    message: "No",
  });
  const read = async (more = {}) => {
    let text = "";
    for await (const event of foo.ai.stream({
      context: { messages: [] },
      ...more,
    })) {
      if (event.type === "text_delta") text += event.delta;
    }
    return text;
  };
  expect(await read()).toBe("ab");
  await expect(read({ fails: true })).rejects.toMatchObject({
    code: "failed",
    reason: "temporary",
  });
});

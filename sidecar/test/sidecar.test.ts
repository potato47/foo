import { afterAll, beforeEach, expect, test } from "bun:test";
import type { Credential } from "@earendil-works/pi-ai";
import {
  fauxAssistantMessage,
  fauxProvider,
  fauxText,
  fauxToolCall,
} from "@earendil-works/pi-ai/providers/faux";
import { Connection } from "../src/connection";
import { KeychainCredentials } from "../src/credentials";
import { parseRequest } from "../src/request";
import { createService } from "../src/service";

/** Two connections that talk to each other, one of them in the place of Foo. */
function connect(
  stored: Record<string, Credential> = {},
  builtin?: Parameters<typeof createService>[1],
) {
  const pipe = () =>
    new TransformStream<Uint8Array, Uint8Array>(
      {},
      { highWaterMark: 1000 },
      { highWaterMark: 1000 },
    );
  const [toSidecar, toFoo] = [pipe(), pipe()];
  const writer = (stream: WritableStream<Uint8Array>) => {
    const writer = stream.getWriter();
    return (line: string) => writer.write(new TextEncoder().encode(line));
  };
  const lines: string[] = [];
  const sendToSidecar = writer(toSidecar.writable);
  const sendToFoo = writer(toFoo.writable);
  const foo = new Connection(sendToSidecar);
  const sidecar = new Connection((line) => {
    lines.push(line);
    return sendToFoo(line);
  });
  foo.handle({
    "credentials.read": async ({ provider }) => stored[provider],
    "credentials.list": async () =>
      Object.entries(stored).map(([providerId, { type }]) => ({
        providerId,
        type,
      })),
    "credentials.write": async ({ provider, credential }) => {
      if (credential) stored[provider] = credential;
      else delete stored[provider];
    },
  });
  sidecar.handle(createService(sidecar, builtin));
  void foo.read(toFoo.readable as unknown as AsyncIterable<Uint8Array>);
  void sidecar.read(toSidecar.readable as unknown as AsyncIterable<Uint8Array>);
  const events = () =>
    lines
      .map((line) => JSON.parse(line))
      .flatMap((message) =>
        "event" in message ? [JSON.parse(message.event)] : [],
      );
  return { foo, stored, events, lines, sendToSidecar };
}

const ask = (text: string, more: object = {}) =>
  JSON.stringify({
    context: { messages: [{ role: "user", content: text }] },
    ...more,
  });

let requests: { headers: Headers; body: any; aborted: boolean }[] = [];
beforeEach(() => void (requests = []));
const server = Bun.serve({
  port: 0,
  async fetch(request) {
    const entry = {
      headers: request.headers,
      body: (await request.json()) as any,
      aborted: false,
    };
    requests.push(entry);
    request.signal.addEventListener("abort", () => (entry.aborted = true));
    const isSlow = entry.body.model === "slow";
    const chunk = (delta: object, finish_reason: string | null = null) =>
      `data: ${JSON.stringify({ id: "a", object: "chat.completion.chunk", choices: [{ index: 0, delta, finish_reason }] })}\n\n`;
    return new Response(
      (async function* () {
        yield chunk({ content: "Hello" });
        if (isSlow) await Bun.sleep(5000);
        yield chunk({ content: " 你好" });
        yield chunk({}, "stop") + "data: [DONE]\n\n";
      })() as any,
      { headers: { "Content-Type": "text/event-stream" } },
    );
  },
});
afterAll(() => server.stop(true));

const endpoint = {
  id: "local",
  name: "Local",
  baseURL: `http://127.0.0.1:${server.port}/v1`,
  models: [
    { id: "org/model", readsImages: false },
    { id: "slow", readsImages: true },
  ],
};

test("lists the providers with what they ask for", async () => {
  const providers = await connect().foo.request<any[]>("providers");
  const find = (id: string) => providers.find((provider) => provider.id === id);
  expect(find("anthropic").fields).toEqual([
    { label: "Anthropic API key", isSecret: true },
  ]);
  expect(
    find("cloudflare-ai-gateway").fields.map(
      (field: { isSecret: boolean }) => field.isSecret,
    ),
  ).toEqual([true, false, false]);
  for (const id of [
    "amazon-bedrock",
    "azure",
    "github-copilot",
    "google-vertex",
    "openai-codex",
    "typesafe",
  ]) {
    expect(find(id)).toBeUndefined();
  }
});

test("signs in and out, and lists only models with an account", async () => {
  const { foo, stored } = connect();
  expect(await foo.request<any[]>("models")).toEqual([]);
  await foo.request("login", {
    provider: "cloudflare-workers-ai",
    values: ["key", "account"],
  });
  expect(stored["cloudflare-workers-ai"]).toEqual({
    type: "api_key",
    key: "key",
    env: { CLOUDFLARE_ACCOUNT_ID: "account" },
  });
  const models = await foo.request<any[]>("models");
  expect(models.length).toBeGreaterThan(0);
  expect(
    models.every((model) => model.id.startsWith("cloudflare-workers-ai/")),
  ).toBe(true);
  await foo.request("logout", { provider: "cloudflare-workers-ai" });
  expect(stored).toEqual({});
});

test("ignores keys in the environment", async () => {
  process.env.ANTHROPIC_API_KEY = "from the environment";
  try {
    expect(await connect().foo.request<any[]>("models")).toEqual([]);
  } finally {
    delete process.env.ANTHROPIC_API_KEY;
  }
});

test("streams from a custom endpoint", async () => {
  const { foo, events, lines } = connect({
    local: { type: "api_key", key: "secret" },
  });
  await foo.request("configure", { version: "9.9", endpoints: [endpoint] });
  expect((await foo.request<any[]>("models")).map((model) => model.id)).toEqual(
    ["local/org/model", "local/slow"],
  );
  await foo.request("stream", {
    request: ask("Hi"),
    defaultModel: "local/org/model",
  });
  expect(events().map((event) => event.type)).toEqual([
    "start",
    "text_start",
    "text_delta",
    "text_delta",
    "text_end",
    "done",
  ]);
  expect(events().at(-1).message.content[0].text).toBe("Hello 你好");
  expect(
    lines.some((line) => line.includes("partial") || line.includes("secret")),
  ).toBe(false);
  expect(requests[0]!.headers.get("authorization")).toBe("Bearer secret");
  expect(requests[0]!.headers.get("user-agent")).toBe("Foo/9.9");
  expect(requests[0]!.body.model).toBe("org/model");
  expect(requests[0]!.body).not.toHaveProperty("max_tokens");
  await foo.request("stream", {
    request: ask("Hi", { model: "local/org/model", options: { maxTokens: 7 } }),
  });
  expect(requests[1]!.body.max_tokens).toBe(7);
});

test("tells what a model can do", async () => {
  const { foo } = connect({ anthropic: { type: "api_key", key: "secret" } });
  const known = {
    id: "known",
    name: "Known",
    readsImages: true,
    reasoning: ["off", "low", "high", "max"],
    contextWindow: 8192,
    maxTokens: 1024,
    price: { input: 2, output: 8 },
  };
  await foo.request("configure", {
    version: "1",
    endpoints: [{ ...endpoint, models: [...endpoint.models, known] }],
  });
  const models = await foo.request<any[]>("models");
  const find = (id: string) => models.find((model) => model.id === id);
  const claude = find("anthropic/claude-opus-5-6");
  expect(claude).toMatchObject({
    contextWindow: 1_000_000,
    maxTokens: 128_000,
    readsImages: true,
  });
  expect(claude.reasoning).toEqual(["low", "medium", "high", "xhigh", "max"]);
  expect(claude.cost.cacheRead).toBeGreaterThan(0);
  expect(claude.cacheLifetime).toEqual({ short: 300, long: 3600 });
  // Nothing is made up for a server that does not tell.
  const { contextWindow, maxTokens, cost, reasoning } = find("local/org/model");
  expect([contextWindow, maxTokens, cost, reasoning]).toEqual([
    undefined,
    undefined,
    undefined,
    ["off"],
  ]);
  expect(find("local/known")).toMatchObject({
    name: "Known",
    contextWindow: 8192,
    maxTokens: 1024,
    reasoning: ["off", "low", "high", "max"],
    cost: { input: 2, output: 8, cacheRead: 2 },
  });
  expect(find("local/org/model").name).toBe("org/model");

  const send = (model: string, options: object) =>
    foo.request("stream", { request: ask("Hi", { model, options }) });
  await send("local/known", { reasoning: "high" });
  expect(requests[0]!.body).toMatchObject({
    reasoning_effort: "high",
    max_tokens: 1024,
  });
  await send("local/known", { reasoning: "off" });
  expect(requests[1]!.body).not.toHaveProperty("reasoning_effort");
  await send("local/known", { reasoning: "max" });
  expect(requests[2]!.body.reasoning_effort).toBe("max");

  const always = {
    id: "always",
    readsImages: false,
    reasoning: ["high"],
    price: { input: 1, output: 1, cacheRead: 0 },
  };
  await foo.request("configure", {
    version: "1",
    endpoints: [{ ...endpoint, models: [always] }],
  });
  const model = (await foo.request<any[]>("models")).find(
    ({ id }) => id === "local/always",
  );
  expect(model.reasoning).toEqual(["high"]);
  expect(model.cost.cacheRead).toBe(0);
});

test("ends the request to the provider when it is cancelled", async () => {
  const { foo, events, sendToSidecar } = connect();
  await foo.request("configure", { version: "1", endpoints: [endpoint] });
  const answer = foo.request("stream", {
    request: ask("Hi", { model: "local/slow" }),
  });
  while (!events().some((event) => event.type === "text_delta"))
    await Bun.sleep(5);
  void sendToSidecar('{"cancel":2}\n');
  await expect(answer).rejects.toMatchObject({ code: "cancelled" });
  for (let i = 0; i < 100 && !requests[0]!.aborted; i++) await Bun.sleep(10);
  expect(requests[0]!.aborted).toBe(true);
});

test("an endpoint that hides a provider can be removed again", async () => {
  const { foo } = connect({ anthropic: { type: "api_key", key: "secret" } });
  const names = async () =>
    (await foo.request<any[]>("models")).map((model) => model.id);
  await foo.request("configure", {
    version: "1",
    endpoints: [{ ...endpoint, id: "anthropic" }],
  });
  expect(await names()).toEqual(["anthropic/org/model", "anthropic/slow"]);
  await foo.request("configure", { version: "1", endpoints: [] });
  expect(await names()).toContain("anthropic/claude-opus-5-6");
});

test("refuses images that the model cannot read", async () => {
  const { foo } = connect();
  await foo.request("configure", { version: "1", endpoints: [endpoint] });
  const content = [{ type: "image", data: "AAAA", mimeType: "image/png" }];
  const request = (model: string) =>
    JSON.stringify({
      model,
      context: { messages: [{ role: "user", content }] },
    });
  await expect(
    foo.request("stream", { request: request("local/org/model") }),
  ).rejects.toThrow("images");
  expect(requests.length).toBe(0);
});

test("speaks the language of Foo", async () => {
  const { foo } = connect();
  await foo.request("configure", {
    version: "1",
    isChinese: true,
    endpoints: [],
  });
  await expect(foo.request("stream", { request: ask("Hi") })).rejects.toThrow(
    "没有默认模型",
  );
  await foo.request("configure", {
    version: "1",
    isChinese: false,
    endpoints: [],
  });
  await expect(foo.request("stream", { request: ask("Hi") })).rejects.toThrow(
    "no default",
  );
});

test("passes tool calls on and reports errors", async () => {
  const faux = fauxProvider({ provider: "faux" });
  const provider = {
    ...faux.provider,
    auth: {
      apiKey: {
        name: "Faux",
        login: async () => ({ type: "api_key" as const }),
        resolve: async () => ({ auth: {} }),
      },
    },
  };
  const { foo, events } = connect({}, [provider]);
  faux.setResponses([
    fauxAssistantMessage(
      [
        fauxText("Let me see"),
        fauxToolCall("weather", { city: "北京" }, { id: "t1" }),
      ],
      {
        stopReason: "toolUse",
      },
    ),
    ...[
      "Overloaded",
      "prompt is too long: 9 tokens > 8 maximum",
      "Your credit balance is too low",
    ].map((errorMessage) =>
      fauxAssistantMessage("", { stopReason: "error", errorMessage }),
    ),
  ]);
  const model = `faux/${faux.getModel().id}`;
  await foo.request("stream", { request: ask("Weather?", { model }) });
  expect(
    events().find((event) => event.type === "toolcall_start"),
  ).toMatchObject({ id: "t1", name: "weather" });
  expect(events().at(-1).reason).toBe("toolUse");
  await expect(
    foo.request("stream", { request: ask("Again", { model }) }),
  ).rejects.toMatchObject({
    code: "failed",
    message: "Overloaded",
    reason: "temporary",
  });
  await expect(
    foo.request("stream", { request: ask("Long", { model }) }),
  ).rejects.toMatchObject({ reason: "contextOverflow" });
  await expect(
    foo.request("stream", { request: ask("Poor", { model }) }),
  ).rejects.toMatchObject({ reason: undefined });
});

test("explains what is missing", async () => {
  const { foo } = connect();
  const stream = (model: string) =>
    foo.request("stream", { request: ask("Hi", { model }) });
  await expect(stream("anthropic/claude-opus-5-6")).rejects.toMatchObject({
    code: "failed",
  });
  await expect(stream("anthropic/nonsense")).rejects.toMatchObject({
    code: "invalidRequest",
  });
  await expect(stream("nonsense")).rejects.toMatchObject({
    code: "invalidRequest",
  });
});

test("refuses everything that could send a key somewhere else", () => {
  const model = "local/slow";
  for (const name of [
    "headers",
    "env",
    "apiKey",
    "baseUrl",
    "fetch",
    "metadata",
    "samplingParams",
  ]) {
    expect(() =>
      parseRequest(ask("Hi", { model, options: { [name]: {} } })),
    ).toThrow(name);
    expect(() => parseRequest(ask("Hi", { model, [name]: {} }))).toThrow(name);
  }
  const object = {
    provider: "anthropic",
    id: "x",
    baseUrl: "https://example.com",
  };
  expect(() => parseRequest(ask("Hi", { model: object }))).toThrow("model");
});

test("fills in messages that are written by hand", () => {
  const messages = [
    { role: "user", content: "Hi" },
    { role: "assistant", content: "Hello" },
    { role: "toolResult", toolCallId: "1", toolName: "a", content: "ok" },
  ];
  const { context } = parseRequest(
    JSON.stringify({ model: "a/b", context: { messages } }),
  );
  expect(context.messages[1]).toMatchObject({
    content: [{ type: "text", text: "Hello" }],
    provider: "a",
    model: "b",
  });
  expect(context.messages[2]).toMatchObject({
    isError: false,
    content: [{ type: "text", text: "ok" }],
  });
  for (const wrong of [
    [],
    [1],
    [{ role: "user" }],
    [{ role: "robot", content: "" }],
    [{ role: "toolResult", content: "" }],
  ]) {
    expect(() =>
      parseRequest(
        JSON.stringify({ model: "a/b", context: { messages: wrong } }),
      ),
    ).toThrow("messages");
  }
});

test("changes credentials one after the other", async () => {
  let value = 0;
  const credentials = new KeychainCredentials({
    async request(method: string, params: any) {
      await Bun.sleep(1);
      if (method === "credentials.write") value = Number(params.credential.key);
      return { type: "api_key", key: String(value) } as any;
    },
  });
  const increase = () =>
    credentials.modify("a", async (current) => ({
      type: "api_key",
      key: String(Number((current as any).key) + 1),
    }));
  await Promise.all([increase(), increase(), increase()]);
  expect(value).toBe(3);
});

test("reads lines that arrive in pieces", async () => {
  const { foo, sendToSidecar, lines } = connect();
  const line = `{"id":77,"method":"nonsense","params":{"text":"${"长".repeat(1000)}"}}\n`;
  for (let i = 0; i < line.length; i += 97)
    await sendToSidecar(line.slice(i, i + 97));
  await foo.request("models");
  expect(
    lines.some(
      (line) => line.includes('"id":77') && line.includes("invalidRequest"),
    ),
  ).toBe(true);
});

import { Failure, type RequestOptions } from "../../sidecar/src/connection";
import { commands } from "./api";

// Foo runs this in the page before anything else, and only in the page itself:
// a frame may belong to another website. The token works only there.
declare const FOO_PAGE: { url: string; token: string };
const { url, token } = FOO_PAGE;

async function post(
  path: string,
  body: unknown,
  { signal, onEvent }: RequestOptions = {},
): Promise<unknown> {
  const response = await fetch(url + path, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}` },
    body: JSON.stringify(body ?? {}),
    signal,
  });
  const fail = ({ code, message, reason }: Failure) =>
    new Failure(code, message, reason);
  if (!response.ok)
    throw fail(((await response.json()) as { error: Failure }).error);
  if (!onEvent) return response.json();

  // One event per line. A failure is the last line.
  let rest = "";
  const receive = (line: string) => {
    const event = JSON.parse(line);
    if (event.error?.code) throw fail(event.error);
    onEvent(line);
  };
  for await (const part of response.body!.pipeThrough(
    new TextDecoderStream(),
  ) as unknown as AsyncIterable<string>) {
    const lines = (rest + part).split("\n");
    rest = lines.pop()!;
    lines.filter(Boolean).forEach(receive);
  }
}

const listeners = new Map<string, Set<(data: unknown) => void>>();
addEventListener("foo:message", (event) => {
  const { name, data } = (event as CustomEvent<{ name: string; data: unknown }>)
    .detail;
  listeners.get(name)?.forEach((listener) => listener(data));
});

Object.defineProperty(globalThis, "foo", {
  value: Object.freeze({
    invoke: (name: string, args?: unknown, call?: RequestOptions) =>
      post(
        "/_foo/invoke",
        { name, arguments: args ?? {} },
        { signal: call?.signal },
      ),
    on(name: string, listener: (data: unknown) => void) {
      const all = listeners.get(name) ?? new Set();
      listeners.set(name, all.add(listener));
      return { remove: () => void all.delete(listener) };
    },
    ...commands((name, body, options) =>
      post(`/_foo/v1/${name.replaceAll(".", "/")}`, body, options),
    ),
  }),
});

import type { RequestOptions } from "../../sidecar/src/connection";

/** Sends a command of Foo, such as `ui.input`. */
export type Send = (
  name: string,
  body: unknown,
  options: RequestOptions,
) => Promise<unknown>;

type Call = Pick<RequestOptions, "signal">;

/** `foo.ui.input(body)` sends the command `ui.input`, so that nothing here has to know the commands. */
function branch(name: string, send: Send): unknown {
  return new Proxy(() => {}, {
    // Nobody can wait for a branch, only for the answer of a command.
    get: (_, member) =>
      typeof member !== "string" || member === "then"
        ? undefined
        : branch(`${name}.${member}`, send),
    apply: (_, __, [body = {}, call]: [unknown, Call?]) =>
      name === "ai.stream"
        ? stream(send, body, call)
        : send(name, body, { signal: call?.signal }),
  });
}

/** The answer of a model while it is written. Leaving the loop ends the request. */
async function* stream(send: Send, body: unknown, call?: Call) {
  const controller = new AbortController();
  const signal = call?.signal
    ? AbortSignal.any([call.signal, controller.signal])
    : controller.signal;
  const events: unknown[] = [];
  let hasEnded = false;
  let wake = () => {};
  const answer = send("ai.stream", body, {
    signal,
    onEvent: (event) => {
      events.push(JSON.parse(event));
      wake();
    },
  }).finally(() => {
    hasEnded = true;
    wake();
  });
  // It is awaited below, but maybe not before it fails.
  answer.catch(() => {});
  try {
    while (true) {
      while (events.length) yield events.shift();
      if (hasEnded) break;
      await new Promise<void>((resolve) => (wake = resolve));
    }
    await answer;
  } finally {
    controller.abort();
  }
}

/** The parts of `foo` that are commands. */
export const commands = (send: Send) =>
  Object.fromEntries(
    ["tool", "ui", "ai", "plugin", "app"].map((module) => [
      module,
      branch(module, send),
    ]),
  );

import { spawn } from "node:child_process";
import type { Readable, Writable } from "node:stream";
import {
  Connection,
  Failure,
  type Methods,
} from "../../sidecar/src/connection";
import { text } from "../../sidecar/src/text";

/** What a plugin has registered, as Foo gets it. */
export interface Offers {
  commands: Map<string, any>;
  interfaces: Map<string, any>;
  trays: Map<string, any>;
  windows: Map<string, any>;
}

/** Starts a plugin in the place of Foo, for tests and for `foo plugin try`. */
export function startPlugin(
  [program, ...args]: string[],
  {
    folder,
    env,
    methods,
  }: {
    folder: string;
    env: Record<string, string | undefined>;
    methods?: Methods;
  },
) {
  // What it prints is for the log, so it must not get between the answers.
  const child = spawn(program!, args, {
    cwd: folder,
    env,
    stdio: ["ignore", 2, 2, "pipe", "pipe"],
  });
  const input = child.stdio[3] as Writable;
  // The program may end before it has read everything.
  input.on("error", () => {});
  const connection = new Connection((line) => void input.write(line));

  const offers: Offers = {
    commands: new Map(),
    interfaces: new Map(),
    trays: new Map(),
    windows: new Map(),
  };
  const ready = Promise.withResolvers<void>();
  // Somebody may only be interested in the end.
  ready.promise.catch(() => {});
  const add = (map: Map<string, any>, key: string) => async (item: any) =>
    void map.set(item[key], item);
  const remove =
    (map: Map<string, any>) =>
    async ({ id }: any) =>
      void map.delete(id);
  const nothing = async () => {};
  connection.handle({
    "command.add": add(offers.commands, "id"),
    "command.remove": remove(offers.commands),
    "interface.add": add(offers.interfaces, "name"),
    "interface.remove": remove(offers.interfaces),
    "tray.add": add(offers.trays, "id"),
    "tray.remove": remove(offers.trays),
    "window.open": add(offers.windows, "id"),
    "window.close": remove(offers.windows),
    ...Object.fromEntries(
      [
        "window.show",
        "window.toggle",
        "window.hide",
        "window.set",
        "tray.show",
        "tray.hide",
        "send",
      ].map((name) => [name, nothing]),
    ),
    ready: async () => ready.resolve(),
    fail: async ({ message }) => ready.reject(new Error(message)),
    request: async ({ name }) => {
      throw new Failure(
        "unavailable",
        text(
          `foo.${name} works only when Foo runs the plugin.`,
          `foo.${name} 只有由 Foo 运行插件时才能使用。`,
        ),
      );
    },
    ...methods,
  });
  void connection.read(child.stdio[4] as Readable);

  const exit = new Promise<number | null>((resolve) => {
    child.on("error", (error) => (ready.reject(error), resolve(null)));
    child.on("exit", (code) => {
      ready.reject(
        new Error(
          text(
            `The program has ended with status ${code}.`,
            `程序已退出，退出码为 ${code}。`,
          ),
        ),
      );
      resolve(code);
    });
  });
  return {
    connection,
    offers,
    ready: ready.promise,
    exit,
    stop: () => (child.kill("SIGTERM"), exit),
  };
}

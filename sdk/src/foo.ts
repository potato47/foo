import { timingSafeEqual } from "node:crypto";
import type {
  Command,
  Foo,
  Interface,
  Menu,
  ServeOptions,
  Tray,
  TrayOptions,
  Window,
  WindowOptions,
} from "foo";
import { openChannel } from "../../sidecar/src/channel";
import { Failure, type Call } from "../../sidecar/src/connection";
import { commands as makeCommands } from "./api";

if (!process.env.FOO_SDK)
  throw new Error("Start this from Foo, or with `foo plugin try`.");

class Invalid extends Failure {
  constructor(message: string) {
    super("invalidRequest", message);
  }
}

const { connection, input } = openChannel();

// What the plugin has registered. Foo knows only the names.
const commands = new Map<string, Command>();
const interfaces = new Map<string, Interface<any>>();
const handlers = new Map<string, (args: any, call: Call) => unknown>();
const trays = new Map<
  string,
  { handle: Tray; options: TrayOptions; clicks: (() => unknown)[] }
>();
const windows = new Map<
  string,
  { handle: Window; onClose?: WindowOptions["onClose"] }
>();
const stops: (() => unknown)[] = [];

// MARK: Requests to Foo

let isReady = false;
let isStopping = false;
const waiting = new Set<Promise<unknown>>();
let problem: unknown;

/** Nobody waits for the answer, but `ready` fails when Foo has refused something. */
function tell(method: string, params: Record<string, unknown>) {
  const answer = connection.request(method, params).catch((error: Error) => {
    // Nobody can show anything after the end.
    if (isStopping) return;
    error.message = `${method} “${params.id ?? params.name ?? params.event}”: ${error.message}`;
    if (isReady) console.error(error.message);
    else problem ??= error;
  });
  waiting.add(answer);
  void answer.finally(() => waiting.delete(answer));
}

/** The functions stay here. */
const data = (options: object): Record<string, unknown> =>
  Object.fromEntries(
    Object.entries(options).filter(([, value]) => typeof value !== "function"),
  );

// MARK: Trays

/** Foo asks for the menu each time it opens, and gets a number for each function. */
async function menu(id: string) {
  const tray = trays.get(id);
  const { menu } = tray?.options ?? {};
  const clicks: (() => unknown)[] = [];
  const describe = (items: Menu): unknown[] =>
    items.map((item) => {
      if (item === "separator") return { kind: "separator" };
      if ("header" in item) return { kind: "header", label: item.header };
      const { click, submenu, ...rest } = item;
      return {
        kind: "item",
        ...rest,
        click: click && clicks.push(click) - 1,
        submenu: submenu && describe(submenu),
      };
    });
  const items = describe(
    (typeof menu === "function" ? await menu() : menu) ?? [],
  );
  if (tray) tray.clicks = clicks;
  return { items };
}

function describeTray(options: Partial<TrayOptions>) {
  const { menu, onClick, ...rest } = options;
  return {
    ...rest,
    hasMenu: menu !== undefined,
    hasClick: onClick !== undefined,
  };
}

function makeTray(id: string): Tray {
  return {
    set(change) {
      const tray = trays.get(id);
      if (!tray) return;
      tray.options = { ...tray.options, ...change } as TrayOptions;
      tell("tray.add", describeTray(tray.options));
    },
    show: () => tell("tray.show", { id }),
    hide: () => tell("tray.hide", { id }),
    remove: () => void (trays.delete(id) && tell("tray.remove", { id })),
  };
}

// MARK: Windows

function makeWindow(id: string): Window {
  const below = (place?: { below: Tray }) => {
    const tray =
      place && [...trays].find(([, { handle }]) => handle === place.below)?.[0];
    return { id, below: tray };
  };
  return {
    show: (place) => tell("window.show", below(place)),
    toggle: (place) => tell("window.toggle", below(place)),
    hide: () => tell("window.hide", { id }),
    close: () => tell("window.close", { id }),
    set: (change) => tell("window.set", { ...change, id }),
  };
}

// MARK: Requests of Foo

function find<Value>(map: Map<string, Value>, name: string): Value {
  const value = map.get(name);
  if (value === undefined) throw new Invalid(`The plugin has no “${name}”.`);
  return value;
}

connection.handle({
  "command.run": async ({ id }, call) => {
    const answer = await find(commands, id).run(call);
    if (typeof answer === "string") return { text: answer };
    if (answer && "copy" in answer)
      return { text: String(answer.copy), output: "copy" };
    if (answer && "toast" in answer)
      return { text: String(answer.toast), output: "toast" };
    return {};
  },
  "interface.run": async ({ name, arguments: args }, call) =>
    find(interfaces, name).run(args, call),
  "page.invoke": async ({ name, arguments: args }, call) =>
    find(handlers, name)(args, call),
  "tray.click": async ({ id }) => {
    const { options, handle } = find(trays, id);
    await options.onClick?.(handle);
  },
  "tray.menu": async ({ id }) => menu(id),
  "menu.click": async ({ id, item }) =>
    void (await trays.get(id)?.clicks[item]?.()),
  "window.closing": async ({ id }) => {
    const window = windows.get(id);
    let isPrevented = false;
    // The function may go on for longer. Foo only waits for its first part.
    const result = window?.onClose?.(
      { preventDefault: () => void (isPrevented = true) },
      window.handle,
    );
    Promise.resolve(result).catch((error) => console.error(error));
    return { isPrevented };
  },
});

// MARK: The end

async function stop() {
  if (isStopping) return;
  isStopping = true;
  for (const body of stops) {
    try {
      await body();
    } catch (error) {
      console.error(error);
    }
  }
  process.exit(0);
}
process.on("SIGTERM", stop);
// Foo has quit, or it has crashed.
void connection.read(input).finally(stop);

// MARK: What plugins use

const cookieName = "foo_secret";

export const foo = {
  dataFolder: process.env.FOO_PLUGIN_DATA!,
  Invalid,

  command(command: Command) {
    commands.set(command.id, command);
    tell("command.add", data(command));
    return {
      remove: () =>
        void (
          commands.delete(command.id) &&
          tell("command.remove", { id: command.id })
        ),
    };
  },
  interface(item: Interface<any>) {
    if (handlers.has(item.name))
      throw new Error(`foo.handle already has “${item.name}”.`);
    interfaces.set(item.name, item);
    // A list, because the order of members is lost on the way.
    const args = Object.entries(item.arguments ?? {}).map(
      ([name, argument]) => ({ name, ...(argument as object) }),
    );
    tell("interface.add", { ...data(item), arguments: args });
    return {
      remove: () =>
        void (
          interfaces.delete(item.name) &&
          tell("interface.remove", { id: item.name })
        ),
    };
  },
  handle(name: string, run: (args: any, call: Call) => unknown) {
    if (interfaces.has(name))
      throw new Error(
        `There is already an interface “${name}”, and pages can invoke it.`,
      );
    handlers.set(name, run);
    return { remove: () => void handlers.delete(name) };
  },

  window(options: WindowOptions) {
    const { id } = options;
    const handle = windows.get(id)?.handle ?? makeWindow(id);
    windows.set(id, { handle, onClose: options.onClose });
    tell("window.open", {
      ...data(options),
      hasClose: options.onClose !== undefined,
    });
    return handle;
  },
  tray(options: TrayOptions) {
    const { id } = options;
    const handle = trays.get(id)?.handle ?? makeTray(id);
    trays.set(id, { handle, options, clicks: [] });
    tell("tray.add", describeTray(options));
    return handle;
  },
  send(event: string, data?: unknown) {
    tell("send", { event, data });
  },

  async ready() {
    await Promise.all(waiting);
    if (problem) {
      // Foo shows it to the author, and does not start the program again.
      await connection.request("fail", { message: (problem as Error).message });
      throw problem;
    }
    await connection.request("ready");
    isReady = true;
  },
  onStop(body: () => unknown) {
    stops.push(body);
  },

  port: () => connection.request<{ port: number; secret: string }>("port"),
  async serve(options: ServeOptions) {
    if (!("Bun" in globalThis))
      throw new Error("foo.serve() needs Bun. Use foo.port() instead.");
    const { port, secret } = await foo.port();
    const expected = Buffer.from(secret);
    const server = Bun.serve<any>({
      ...(options as object),
      hostname: "127.0.0.1",
      port,
      // Otherwise, Bun ends a request that takes longer than 10 seconds.
      idleTimeout: 0,
      fetch(request, server) {
        // Any program and any website can send requests to a local port. Only
        // those of Foo contain the secret.
        const given = Buffer.from(
          new Bun.CookieMap(request.headers.get("cookie") ?? "").get(
            cookieName,
          ) ?? "",
        );
        if (
          given.length !== expected.length ||
          !timingSafeEqual(given, expected)
        ) {
          return new Response("Open this page in Foo.", { status: 403 });
        }
        return options.fetch(request, server) as Response;
      },
    } as Bun.Serve.Options<any>);
    return { url: `http://localhost:${port}`, stop: () => server.stop(true) };
  },

  ...makeCommands((name, body, options) =>
    connection.request("request", { name, arguments: body }, options),
  ),
} as unknown as Foo;

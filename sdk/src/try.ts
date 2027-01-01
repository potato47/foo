import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { Failure } from "../../sidecar/src/connection";
import { setLanguage, text } from "../../sidecar/src/text";
import { startPlugin } from "./host";

// `foo plugin try`: runs a plugin as the terminal and not as Foo, so nobody has
// to agree. The functions of Foo do not work here.
const { positionals, values } = parseArgs({
  allowPositionals: true,
  options: {
    call: { type: "string" },
    with: { type: "string", default: "{}" },
    run: { type: "string" },
    chinese: { type: "boolean", default: false },
  },
});
setLanguage(values.chinese);
const folder = resolve(positionals[0] ?? ".");
const sdk = resolve(import.meta.dirname);

/** Like Foo, which has more to say about each mistake. */
function complete(
  { name, arguments: known }: any,
  given: Record<string, unknown>,
) {
  const unknown = Object.keys(given).find(
    (key) => !known.some((argument: any) => argument.name === key),
  );
  if (unknown)
    throw new Failure(
      "invalidRequest",
      text(
        `“${name}” has no argument “${unknown}”.`,
        `“${name}”没有参数“${unknown}”。`,
      ),
    );
  const result = { ...given };
  for (const { name, required, default: standard, values } of known) {
    result[name] ??= standard;
    if (result[name] === undefined) {
      delete result[name];
      if (required)
        throw new Failure(
          "invalidRequest",
          text(`“${name}” is missing.`, `缺少“${name}”。`),
        );
    } else if (values && !values.includes(result[name])) {
      const all = values.join(", ");
      throw new Failure(
        "invalidRequest",
        text(`“${name}” must be one of ${all}.`, `“${name}”只能是 ${all}。`),
      );
    }
  }
  return result;
}

function find(map: Map<string, any>, name: string) {
  const item = map.get(name);
  if (item) return item;
  const all = [...map.keys()].join(", ") || "–";
  throw new Failure(
    "invalidRequest",
    text(
      `The plugin has no “${name}”. It has: ${all}`,
      `插件没有“${name}”，现有：${all}`,
    ),
  );
}

const freePort = () =>
  new Promise<number>((resolve) => {
    const server = createServer().listen(0, "127.0.0.1", () => {
      const { port } = server.address() as { port: number };
      server.close(() => resolve(port));
    });
  });

// Its real data stays as it is.
const data = mkdtempSync(join(tmpdir(), "foo-try-"));
let plugin: ReturnType<typeof startPlugin> | undefined;
try {
  const { command } = JSON.parse(
    readFileSync(join(folder, "plugin.json"), "utf8"),
  );
  let port: Promise<{ port: number; secret: string }> | undefined;
  plugin = startPlugin(command, {
    folder,
    env: {
      ...process.env,
      FOO_PLUGIN_DATA: data,
      NODE_PATH: sdk,
      FOO_SDK: join(sdk, "foo/index.js"),
    },
    methods: {
      port: () =>
        (port ??= freePort().then((port) => ({
          port,
          secret: crypto.randomUUID(),
        }))),
    },
  });
  const timer = setTimeout(() => {
    console.error(
      text(
        "The program has not called `foo.ready()` within 30 seconds.",
        "程序没有在 30 秒内调用 `foo.ready()`。",
      ),
    );
    void plugin!.stop().then(() => process.exit(1));
  }, 30_000);
  await plugin.ready;
  clearTimeout(timer);
  const { offers, connection } = plugin;
  for (const { id, view, file } of [
    ...offers.trays.values(),
    ...offers.windows.values(),
  ]) {
    const name = view?.file ?? file;
    if (name && !existsSync(join(folder, name))) {
      throw new Error(
        text(
          `“${id}”: “${name}” does not exist.`,
          `“${id}”：“${name}”不存在。`,
        ),
      );
    }
  }
  if (values.call !== undefined) {
    const args = complete(
      find(offers.interfaces, values.call),
      JSON.parse(values.with),
    );
    const answer = await connection.request("interface.run", {
      name: values.call,
      arguments: args,
    });
    console.log(
      typeof answer === "string" ? answer : JSON.stringify(answer, null, 2),
    );
  } else if (values.run !== undefined) {
    find(offers.commands, values.run);
    const { text } = await connection.request<{ text?: string }>(
      "command.run",
      { id: values.run },
    );
    if (text) console.log(text);
    for (const window of offers.windows.values())
      console.log("window ", JSON.stringify(window));
  } else {
    const all = {
      command: "commands",
      interface: "interfaces",
      tray: "trays",
      window: "windows",
    } as const;
    for (const [kind, map] of Object.entries(all)) {
      for (const item of offers[map].values())
        console.log(kind.padEnd(10), JSON.stringify(item));
    }
  }
} catch (error) {
  console.error((error as Error).message);
  // The same as `foo plugin call`.
  process.exitCode =
    error instanceof Failure && error.code === "invalidRequest" ? 64 : 1;
} finally {
  await plugin?.stop();
  rmSync(data, { recursive: true, force: true });
}
process.exit();

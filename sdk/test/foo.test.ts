import { afterAll, beforeAll, expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { Methods } from "../../sidecar/src/connection";
import { startPlugin } from "../src/host";

// The bundle, as a plugin gets it from Foo.
let folder: string;
beforeAll(async () => {
  folder = await mkdtemp(join(tmpdir(), "foo-sdk-"));
  const build = await Bun.$`bun run --silent build --outdir ${folder}/sdk`
    .cwd(join(import.meta.dir, ".."))
    .quiet()
    .nothrow();
  expect(build.stderr.toString()).toBe("");
});
afterAll(() => rm(folder, { recursive: true }));

const free = () => {
  const server = Bun.serve({ port: 0, fetch: () => new Response() });
  const port = server.port!;
  server.stop(true);
  return port;
};

function start(
  command = ["bun", "--no-install", join(import.meta.dir, "plugin.ts")],
  methods: Methods = {},
) {
  const requests: [string, unknown][] = [];
  const record = (name: string) => async (params: unknown) =>
    void requests.push([name, params]);
  const port = free();
  const plugin = startPlugin(command, {
    folder,
    env: {
      PATH: process.env.PATH,
      FOO_SDK: `${folder}/sdk/foo/index.js`,
      NODE_PATH: `${folder}/sdk`,
      FOO_PLUGIN_DATA: folder,
    },
    methods: {
      port: async () => ({ port, secret: "secret" }),
      send: record("send"),
      "window.hide": record("window.hide"),
      ...methods,
    },
  });
  return {
    ...plugin,
    requests,
    request: plugin.connection.request.bind(
      plugin.connection,
    ) as typeof plugin.connection.request,
  };
}

test("registers, answers and stops", async () => {
  const { offers, ready, request, requests, stop } = start();
  await ready;
  expect([...offers.commands.values()]).toEqual([
    { id: "open", title: "Open", inPanel: true },
    { id: "copy", title: "Copy" },
  ]);
  expect(offers.interfaces.get("add")).toEqual({
    name: "add",
    arguments: [{ name: "by", type: "integer", default: 1 }],
  });
  const icon = {
    id: "main",
    symbol: "number",
    view: { file: "ui/index.html", width: 200 },
    hasMenu: true,
    hasClick: false,
  };
  expect(offers.trays.get("main")).toEqual({ ...icon, title: "1" });

  expect(
    await request<any>("interface.run", { name: "add", arguments: { by: 4 } }),
  ).toEqual({ count: 5 });
  expect(offers.trays.get("main")).toEqual({ ...icon, title: "5" });
  expect(requests).toEqual([["send", { event: "count", data: 5 }]]);
  expect(await request<any>("command.run", { id: "copy" })).toEqual({
    text: "5",
    output: "copy",
  });
  expect(
    await request<any>("page.invoke", {
      name: "greet",
      arguments: { name: "Ann" },
    }),
  ).toBe("Hello, Ann");
  await expect(
    request("interface.run", { name: "add", arguments: { by: 101 } }),
  ).rejects.toMatchObject({
    code: "invalidRequest",
    message: "Too much",
  });
  await expect(request("command.run", { id: "gone" })).rejects.toMatchObject({
    code: "invalidRequest",
  });

  // The window decides whether it closes.
  expect(await request<any>("command.run", { id: "open" })).toEqual({});
  expect(offers.windows.get("main")).toEqual({
    id: "main",
    file: "ui/index.html",
    hasClose: true,
  });
  expect(await request<any>("window.closing", { id: "main" })).toEqual({
    isPrevented: true,
  });
  expect(requests.at(-1)).toEqual(["window.hide", { id: "main" }]);

  const { items } = await request<any>("tray.menu", { id: "main" });
  expect(items).toEqual([
    { kind: "header", label: "Count" },
    { kind: "item", label: "Reset", checked: false, click: 0 },
    { kind: "separator" },
    {
      kind: "item",
      label: "More",
      submenu: [{ kind: "item", label: "Ten", click: 1 }],
    },
  ]);
  await request("menu.click", { id: "main", item: 0 });
  expect(await request<any>("window.closing", { id: "main" })).toEqual({
    isPrevented: false,
  });

  expect(await stop()).toBe(0);
  expect(await Bun.file(`${folder}/stopped`).text()).toBe("yes");
});

test("uses the commands of Foo", async () => {
  let wasCancelled = false;
  const { ready, request, stop } = start(undefined, {
    request: async ({ name, arguments: body }, { emit, signal }) => {
      if (name === "ui.input") return { text: `${body.message}?` };
      for (const delta of ["a", "b"])
        await emit(JSON.stringify({ type: "text_delta", delta }));
      // The program leaves the loop, which ends this as well.
      await new Promise((resolve) => signal.addEventListener("abort", resolve));
      wasCancelled = true;
    },
  });
  await ready;
  expect(
    await request<any>("interface.run", { name: "ask", arguments: {} }),
  ).toEqual({ text: "Name?" });
  expect(
    await request<any>("interface.run", { name: "stream", arguments: {} }),
  ).toBe("ab");
  expect(wasCancelled).toBe(true);

  const controller = new AbortController();
  const answer = request(
    "interface.run",
    { name: "wait", arguments: {} },
    { signal: controller.signal },
  );
  controller.abort();
  await expect(answer).rejects.toMatchObject({ code: "cancelled" });
  await stop();
});

test("serves only the pages of the plugin", async () => {
  const { ready, request, stop } = start();
  await ready;
  const url = await request<string>("interface.run", {
    name: "url",
    arguments: {},
  });
  expect((await fetch(url)).status).toBe(403);
  expect(
    (await fetch(url, { headers: { Cookie: "foo_secret=wrong!" } })).status,
  ).toBe(403);
  expect(
    await (
      await fetch(`${url}/a`, { headers: { Cookie: "foo_secret=secret" } })
    ).text(),
  ).toBe("/a");
  await stop();
});

test("fails to start when Foo refuses something", async () => {
  const { ready, exit } = start(undefined, {
    "command.add": async () => {
      throw new Error("No such symbol");
    },
  });
  await expect(ready).rejects.toThrow("command.add “open”: No such symbol");
  expect(await exit).toBe(1);
});

test("works in Node", async () => {
  if (!Bun.which("node")) return;
  const file = join(folder, "node.mjs");
  await Bun.write(
    file,
    `const { foo } = await import(process.env.FOO_SDK);
     foo.interface({ name: "add", run: () => foo.port() });
     await foo.ready();`,
  );
  const { ready, request, stop } = start(["node", file]);
  await ready;
  expect(
    await request<any>("interface.run", { name: "add", arguments: {} }),
  ).toMatchObject({ secret: "secret" });
  expect(await stop()).toBe(0);
});

import { afterAll, expect, test } from "bun:test";
import { mkdir, mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";
import { startPlugin } from "../src/host";

// The code in `foo plugin guide` is part of a Swift file, and people copy it.
const guide = await Bun.file(
  join(
    import.meta.dir,
    "../../Packages/FooKit/Sources/FooCLIKit/PluginGuide.swift",
  ),
).text();
const code = (name: string) => {
  const [, text] =
    guide.match(new RegExp(`static let ${name} = #"""\\n([^]*?)\\n    """#`)) ??
    [];
  if (!text) throw new Error(`The guide has no ${name}.`);
  return text.replaceAll(/^ {4}/gm, "");
};

// Inside of this folder, so that the types of Bun are found.
const folder = await mkdtemp(join(import.meta.dir, "../.guide-"));
afterAll(() => rm(folder, { recursive: true }));
await Bun.write(join(folder, "main.ts"), code("program"));

test("the example has the right types", async () => {
  // The page is JavaScript, but it can still have mistakes.
  const [, page] =
    code("page").match(/<script type="module">([^]*?)<\/script>/) ?? [];
  await Bun.write(
    join(folder, "page.ts"),
    `declare const foo: import("foo").Page, list: any, button: any;\n${page}\nexport {};`,
  );
  await Bun.write(
    join(folder, "tsconfig.json"),
    JSON.stringify({
      extends: "../tsconfig.json",
      compilerOptions: {
        noImplicitAny: false,
        lib: ["esnext", "dom", "dom.iterable"],
      },
      files: ["main.ts", "page.ts", "../foo.d.ts"],
      include: [],
    }),
  );
  const check = Bun.spawn([process.execPath, "check", "--project", folder], {
    stdout: "pipe",
    stderr: "pipe",
  });
  const output = (await check.stdout.text()) + (await check.stderr.text());
  expect(await check.exited, output).toBe(0);
}, 30_000);

test("the example runs", async () => {
  const sdk = join(folder, "sdk"),
    data = join(folder, "data");
  await mkdir(data);
  await Bun.$`bun build.ts --outdir ${sdk}`
    .cwd(join(import.meta.dir, ".."))
    .quiet();
  const { command } = JSON.parse(code("manifest"));
  const plugin = startPlugin(command, {
    folder,
    env: {
      PATH: process.env.PATH,
      NODE_PATH: sdk,
      FOO_SDK: join(sdk, "foo/index.js"),
      FOO_PLUGIN_DATA: data,
    },
  });
  await plugin.ready;
  expect([
    ...plugin.offers.interfaces.keys(),
    ...plugin.offers.commands.keys(),
  ]).toEqual(["add", "new"]);
  const add = (text: string) =>
    plugin.connection.request<unknown>("interface.run", {
      name: "add",
      arguments: { text },
    });
  expect(await add("Milk")).toEqual({ count: 1 });
  expect(plugin.offers.trays.get("main").title).toBe("1");
  await expect(add(" ")).rejects.toThrow("text is empty");
  expect(
    await plugin.connection.request<unknown>("page.invoke", {
      name: "list",
      arguments: {},
    }),
  ).toEqual(["Milk"]);
  await plugin.stop();
}, 30_000);

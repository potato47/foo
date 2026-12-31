import { afterAll, expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";

// The code in `foo plugin guide` is part of a Swift file, and people copy it.
const guide = await Bun.file(join(import.meta.dir, "../../Packages/FooKit/Sources/FooCLIKit/PluginGuide.swift")).text();
const code = (name: string) => {
  const [, text] = guide.match(new RegExp(`static let ${name} = #"""\\n([^]*?)\\n    """#`)) ?? [];
  if (!text) throw new Error(`The guide has no ${name}.`);
  return text;
};

// Inside of this folder, so that the types of Bun are found.
const folder = await mkdtemp(join(import.meta.dir, "../node_modules/.guide-"));
afterAll(() => rm(folder, { recursive: true }));

test("the code in the guide has the right types", async () => {
  const use = `
    export async function use() {
      const { text } = await foo("/ui/input", { message: "Name" });
      await foo("/tool/screenshot/capture", { target: "area", output: text });
      for await (const event of stream({ context: { messages: [] } })) if (event.type === "text_delta") event.delta;
      const { models, defaultModel } = await foo("/ai/models", {});
      const model = models.find(({ id }) => id === defaultModel);
      const { usage } = await foo("/ai/complete", { context: { messages: [] }, options: { reasoning: model?.reasoning.at(-1) } });
      usage.cacheRead / (usage.input + usage.cacheRead + usage.cacheWrite) + (model?.contextWindow ?? 0);
      // @ts-expect-error
      await foo("/ui/choose", { message: "No choices" });
    }`;
  await Bun.write(join(folder, "api.ts"), code("api") + use);
  await Bun.write(join(folder, "server.ts"), `${code("server")}\nexport {};`);
  // The page has no types, but it can still have mistakes.
  const [, page] = code("staticPage").match(/<script type="module">([^]*?)<\/script>/) ?? [];
  await Bun.write(join(folder, "page.ts"), `// @ts-nocheck\n${page}`);
  await Bun.write(
    join(folder, "tsconfig.json"),
    JSON.stringify({ extends: "../../tsconfig.json", files: ["api.ts", "server.ts", "page.ts"], include: [] }),
  );
  const check = Bun.spawn(["bun", "x", "tsc", "--project", folder], { cwd: join(import.meta.dir, "..") });
  expect(await check.stdout.text()).toBe("");
  expect(await check.exited).toBe(0);
}, 30_000);

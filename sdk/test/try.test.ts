import { afterAll, expect, test } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

const sdk = await mkdtemp(join(tmpdir(), "foo-try-sdk-"));
afterAll(() => rm(sdk, { recursive: true }));
await Bun.$`bun build.ts --outdir ${sdk}`
  .cwd(join(import.meta.dir, ".."))
  .quiet();

const run = async (...args: string[]) => {
  const { stdout, stderr, exitCode } = await Bun.$`bun ${sdk}/try.js ${args}`
    .quiet()
    .nothrow();
  return {
    output: stdout.toString().trim(),
    error: stderr.toString(),
    exitCode,
  };
};
const example = (name: string) =>
  join(import.meta.dir, "../../examples/plugins", name);

test("lists what the examples register", async () => {
  const [counter, timer, ask] = await Promise.all(
    ["counter", "timer", "ask"].map((name) => run(example(name))),
  );
  expect(counter!.output).toContain(`"name":"by"`);
  expect(counter!.error).toContain("Counting from 0");
  expect(timer!.output).toMatch(/^tray .*"file":"ui\/index.html"/m);
  expect(ask!.output).toMatch(/^interface .*"name":"ask"/m);
  for (const { exitCode } of [counter!, timer!, ask!]) expect(exitCode).toBe(0);
}, 20_000);

test("calls and runs like Foo", async () => {
  const counter = example("counter");
  const results = await Promise.all([
    run(counter, "--call", "add"),
    run(counter, "--call", "add", "--with", `{"by": 5}`),
    run(counter, "--call", "add", "--with", `{"to": 5}`),
    run(counter, "--call", "nonsense"),
    run(counter, "--run", "open"),
    run(example("ask"), "--call", "ask", "--with", `{"question": "Hi"}`),
    run(import.meta.dir),
  ]);
  expect(results.map(({ exitCode }) => exitCode)).toEqual([
    0, 0, 64, 64, 0, 1, 1,
  ]);
  expect(JSON.parse(results[0]!.output)).toEqual({ count: 1 });
  expect(JSON.parse(results[1]!.output)).toEqual({ count: 5 });
  expect(results[4]!.output).toContain("ui/index.html");
  expect(results[5]!.error).toContain("only when Foo runs");
}, 20_000);

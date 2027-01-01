// An example of a plugin for Foo: a window, commands, and interfaces for scripts.
import { foo } from "foo";

const file = Bun.file(`${foo.dataFolder}/count.json`);
let count: number = (await file.exists()) ? (await file.json()).count : 0;

async function set(next: number) {
  count = next;
  await Bun.write(file, JSON.stringify({ count }));
  // The page shows it, whoever has changed it.
  foo.send("count", count);
  return { count };
}

foo.command({
  id: "open",
  title: "计数器",
  inPanel: true,
  run: () =>
    foo.window({ id: "main", file: "ui/index.html", width: 420, height: 320 }),
});
foo.command({
  id: "reset",
  title: "计数清零",
  symbol: "arrow.counterclockwise",
  run: async () => {
    await set(0);
    return { toast: "已清零" };
  },
});

// The page uses them as well.
foo.interface({ name: "get", description: "读取计数", run: () => ({ count }) });
foo.interface({
  name: "add",
  description: "增加计数",
  arguments: {
    by: { type: "integer", description: "增加多少，可以是负数", default: 1 },
  },
  run: ({ by }) => set(count + by),
});

// Before `ready`, because `foo plugin try` ends the program soon after it.
console.log(`Counting from ${count}`);
await foo.ready();

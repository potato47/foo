import { foo } from "foo";

console.log("only for the log");
let count = 1;
const tray = foo.tray({
  id: "main",
  symbol: "number",
  title: "1",
  view: { file: "ui/index.html", width: 200 },
  menu: async () => [
    { header: "Count" },
    { label: "Reset", checked: count === 0, click: () => void (count = 0) },
    "separator",
    {
      label: "More",
      submenu: [{ label: "Ten", click: () => void (count = 10) }],
    },
  ],
});
const window = () =>
  foo.window({
    id: "main",
    file: "ui/index.html",
    onClose: (event, window) => {
      if (count === 0) return;
      event.preventDefault();
      window.hide();
    },
  });
foo.command({ id: "open", title: "Open", inPanel: true, run: window });
foo.command({ id: "copy", title: "Copy", run: () => ({ copy: `${count}` }) });
foo.command({ id: "gone", title: "Gone", run: () => {} }).remove();
foo.interface({
  name: "add",
  arguments: { by: { type: "integer", default: 1 } },
  run({ by }) {
    if (by > 100) throw new foo.Invalid("Too much");
    count += by;
    tray.set({ title: `${count}` });
    foo.send("count", count);
    return { count };
  },
});
foo.interface({
  name: "wait",
  run: (_, { signal }) =>
    new Promise((resolve) => signal.addEventListener("abort", resolve)),
});
foo.interface({ name: "ask", run: () => foo.ui.input({ message: "Name" }) });
foo.interface({
  name: "stream",
  async run() {
    let text = "";
    for await (const event of foo.ai.stream({ context: { messages: [] } })) {
      if (event.type === "text_delta") text += event.delta;
      if (text === "ab") break;
    }
    return text;
  },
});
foo.handle("greet", ({ name }) => `Hello, ${name}`);
foo.onStop(async () => {
  await Bun.sleep(20);
  await Bun.write(`${foo.dataFolder}/stopped`, "yes");
});
const { url } = await foo.serve({
  fetch: (request) => new Response(new URL(request.url).pathname),
});
foo.interface({ name: "url", run: () => url });
await foo.ready();

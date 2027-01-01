// An example of a plugin for Foo: an icon in the menu bar with a view.
import { foo } from "foo";

// The page counts, because it goes on running while nobody sees it.
const tray = foo.tray({
  id: "main",
  symbol: "timer",
  view: { file: "ui/index.html", width: 260, height: 210 },
  // For a right click.
  menu: [
    { header: "开始倒计时" },
    ...[5, 15, 25].map((minutes) => ({
      label: `${minutes} 分钟`,
      click: () => foo.send("start", minutes),
    })),
  ],
});

// macOS hides icons when the menu bar is full, so there is another way to the view.
foo.command({
  id: "open",
  title: "倒计时",
  inPanel: true,
  run: () => tray.show(),
});
foo.command({
  id: "now",
  title: "拷贝当前日期和时间",
  symbol: "clock",
  // The Swedish format is 2026-01-31 12:00:00.
  run: () => ({ copy: new Date().toLocaleString("sv-SE") }),
});

// For the page.
foo.handle("title", ({ title }: { title?: string }) => tray.set({ title }));
foo.handle("done", () =>
  foo.ui.confirm({ message: "时间到", canCancel: false }),
);

await foo.ready();

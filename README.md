# Foo

macOS 上的个人插件平台。用几行 TypeScript 写出自己的小工具，它就能拥有窗口、状态栏图标、指令和快捷键，也能供脚本和 AI 代理调用。

- **现成的能力**：截图、录屏、文字识别、向你提问和 AI 模型，插件声明权限后就能使用。
- **不用搭环境**：运行程序的 Bun 和 `foo` 模块都由 Foo 提供。
- **自己的插件源**：一个文件夹或网址就是一个源，由 Foo 安装、更新，并检查依赖是否兼容。
- **由你决定**：插件只能由你启用，启用前会列出它要运行的命令和权限。

Foo 自带截图、录屏、文件预览和应用搜索，除应用搜索外也能用 `foo` 命令调用。

## 安装

**[下载 Foo.dmg](https://github.com/potato47/foo/releases/latest/download/Foo.dmg)**，打开后将 Foo 拖入“应用程序”。需要 macOS 27 和 Apple 芯片。

## 编写插件

插件是一个文件夹。`plugin.json` 说明它是谁、怎样启动：

```json
{
  "id": "today",
  "name": "今天",
  "command": ["bun", "main.ts"]
}
```

`main.ts` 注册它提供的内容，这里是一条可以搜索、也可以设置快捷键的指令：

```ts
import { foo } from "foo";

foo.command({
  id: "copy",
  title: "拷贝今天的日期",
  run: () => ({ copy: new Date().toLocaleDateString("zh-CN") }),
});

await foo.ready();
```

在“设置 › 命令行”中安装 `foo` 命令，试用后添加到 Foo，再到“设置 › 插件”中启用：

```bash
foo plugin try ./today --run copy
foo plugin install ./today
```

`foo plugin guide` 输出完整的开发指引，也可以直接交给 AI 代理。更多例子见 [examples/plugins](examples/plugins)。

## 参与开发

见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 许可

[MIT](LICENSE)

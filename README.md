# Foo

常驻 macOS 菜单栏的个人工具箱。目前包含截图、录屏和应用搜索，所有功能都能从命令行调用，其他程序还能通过它向你提问，或使用你的 [AI 账户](#ai-模型)；还可以用任何语言编写[插件](#插件)。

需要 macOS 27 和 Apple 芯片。界面支持简体中文与英文，外观可跟随系统或固定为浅色、深色。

## 安装

**[下载 Foo.dmg](https://github.com/potato47/foo/releases/latest/download/Foo.dmg)**（始终为最新版本）

打开后将 Foo 拖入“应用程序”。首次打开时按引导授予“录屏与系统录音”权限。各版本的说明见 [Releases](https://github.com/potato47/foo/releases)。

Foo 每天检查一次更新，发现新版本时在面板和右键菜单中提示，由你确认后安装。可在“设置 › 通用”中关闭，或在“设置 › 关于”中手动检查。

| 权限 | 用途 | 是否必需 |
|---|---|---|
| 录屏与系统录音 | 截图、录屏 | 必需 |
| 麦克风 | 录制人声 | 可选 |
| 输入监控 | 在录屏中显示按键 | 可选 |
| 辅助功能 | 长截图自动滚动 | 可选 |

## 使用

点按菜单栏图标打开面板。菜单栏太满时 macOS 会隐藏图标，这时用 ⌥⌘2 打开面板，或再次打开 Foo。

| 默认快捷键 | 功能 |
|---|---|
| ⌥Space | 搜索应用和指令 |
| ⌥⌘2 | 显示面板 |
| ⌥⌘3 | 截取屏幕 |
| ⌥⌘4 | 截取区域 |
| ⌥⌘5 | 截取窗口 |
| ⌥⌘6 | 开始或停止录屏 |

- **截图**：标注、贴图、文字识别、长截图、取色与放大镜。
- **录屏**：屏幕、窗口或区域；系统声音与麦克风；暂停；显示点击和按键；裁剪并导出 MP4、MOV、GIF。
- **搜索**：打开应用，或运行 Foo 的指令。支持中英文名、拼音和首字母，例如 `wx`、`weixin`、`wechat` 都能找到微信；常用的会排到前面，已打开的插件窗口排在最前面。

选区时：拖动框选，点按选中窗口；方向键移动 1 点，加 ⇧ 移动 10 点；C 拷贝指针处的颜色；回车完成，Esc 取消。

点按“保存…”（⌘S）时，由你选择位置、文件名和格式，默认是“设置 › 截图”中的文件夹。取消后，标注窗口保持打开，选区截图留在历史记录中。截取窗口或屏幕后自动保存时不询问，直接存入该文件夹。

搜索时：↑↓ 选择，回车打开，⌘1–⌘8 直接打开对应的一项，⌘回车在访达中显示应用，Esc 关闭。使用记录只保存在本机。

⌥Space 也是 ChatGPT、Gemini 等应用常用的快捷键。有冲突时，在“设置 › 键盘快捷键”中换一个。

## 命令行

在“设置 › 命令行”中启用并安装。截图、录屏和 AI 模型需要[另外打开](#权限)。

| 命令 | 内容 | 默认 |
|---|---|---|
| `foo tool screenshot` | 截图、识别文字、取色、贴图 | 关闭 |
| `foo tool recording` | 录屏、转换视频 | 关闭 |
| `foo ui` | [向用户提问](#向用户提问) | 开放 |
| `foo ai` | [AI 模型](#ai-模型) | 关闭 |
| `foo plugin` | [插件](#插件) | 开放 |
| `foo app` | 设置、面板和状态 | 开放 |

```bash
foo tool screenshot area --copy                                  # 框选并拷贝
foo tool screenshot area --rect 0,0,800,600 -o corner.png        # 指定区域
foo tool screenshot windows                                      # 窗口编号
foo tool screenshot window --window 1234 --format jpeg -o - > w.jpg
foo tool screenshot scroll -o page.png                           # 长截图
foo tool screenshot ocr receipt.png
foo tool recording start screen --system-audio --duration 10 -o demo.mov
foo tool recording export demo.mov demo.gif --from 1 --to 4 --width 640
foo app config set appearance.mode dark
foo app status                                                   # 版本、权限和已开放的命令
```

`foo -h` 只列出已开放的命令，`foo help <命令>` 列出它的全部选项，多数命令支持 `--json`。结果写到标准输出，提示写到标准错误。

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 1 | 失败，或 `foo ui` 等待超时 |
| 3 | 用户取消 |
| 4 | 缺少系统权限 |
| 5 | 无法连接 Foo |
| 6 | 未开放，见[权限](#权限) |
| 64 | 参数错误 |

### 权限

`foo` 使用的是 Foo 的录屏权限，macOS 不会再询问，所以由你在“设置 › 命令行”中决定开放哪些部分。开关对你运行的所有程序生效，不区分调用方：能运行 `foo` 的程序本来就能以你的身份做很多事。

- 未开放时不弹窗询问，直接以退出码 6 结束。开关只能在设置窗口中修改，没有对应的命令。
- 打开截图或录屏后，任何程序都能随时看到屏幕，或录制屏幕和声音。
- 打开 AI 模型后，任何程序都能用你的账户发送请求，可能产生费用。
- [插件](#插件)不受这些开关影响，它的权限在启用时单独确认。

“查看调用记录”列出每次调用的时间、程序或插件、命令和结果，包括被拒绝的。查询状态和更改插件的状态栏图标可能很频繁，只在失败时记录。记录只保存在本机的 `~/Library/Application Support/dev.semicoder.foo/Audit/`，每天一个 JSON Lines 文件，保留 30 天；其中不含提问的内容与回答、识别出的文字、设置的值、与 AI 模型的对话，以及调用插件的参数和结果。

开关保存在钥匙串中，其他程序无法修改；若被改动，Foo 会拒绝所有调用，直到你在设置中重置。“快捷指令”中的 Foo 操作不受这里限制。

### 向用户提问

`foo ui` 类似“快捷指令”中的“显示提醒”“要求输入”“从列表中选取”：在所有窗口上方弹出面板，等你回答后把结果交给调用它的程序。脚本可以直接运行，应用可以把它作为子进程启动。

```bash
foo ui alert "备份已完成"
foo ui confirm "部署到生产环境？" --button 部署 --destructive && ./deploy.sh
foo ui confirm "保存更改？" --button 保存 --button 不保存      # 输出所按按钮的标题
name=$(foo ui input "分支名称" --placeholder feature/…)
foo ui input "提交说明" --multiline
foo ui input "密码" --secure
foo ui choose "选择环境" staging production --selected staging
git branch --format='%(refname:short)' | foo ui choose "要删除的分支" --multiple
```

- 回答写到标准输出，退出码为 0。取消时没有输出，退出码为 3；超时为 1。
- 列表可用文字、拼音或首字母筛选。多行输入和多选按 ⌘↩ 完成，Esc 取消。
- 一次只显示一个，其余依次等待。`--timeout <秒>` 限定总的等待时间。
- 调用它的程序退出后，面板随之关闭。
- 面板出现后会忽略按键，直到键盘停顿半秒，避免把正在输入的内容当作回答。
- 面板上的“来自 …”由调用方的进程名得出，只供辨认，不能证明来源。插件提问时，显示的始终是插件的名称。

## AI 模型

在“设置 › AI”中启用并添加账户后，脚本、AI 代理和插件就能通过 `foo ai` 使用同一组账户，不必各自管理 API key。在命令行中使用前，要先在“设置 › 命令行”中[打开](#权限)。请求可能产生费用。

```bash
foo ai ask "用一句话解释 QUIC"
git diff | foo ai ask "写一条提交日志" --file -
foo ai ask "图中有什么？" --file photo.png --model anthropic/claude-opus-5-6
foo ai ask - --system "只回答是或否" --reasoning high < question.txt
foo ai models                                # 可以使用的模型，* 为默认模型
foo ai models --json                         # 包括上下文窗口、最大输出、思考深度、价格和缓存时间
```

- **账户**：支持 Anthropic、OpenAI、Google、DeepSeek、OpenRouter、Kimi、智谱等服务商的 API key，以及 Ollama、LM Studio、vLLM 等提供 OpenAI 兼容接口的服务器。API key 和服务器地址保存在钥匙串中，只能在设置窗口中修改；不会读取环境变量中的 API key。
- **自己的服务器**：接口不会说明模型的能力，可以在设置中填写上下文窗口、最大输出和是否支持思考。
- **默认模型**：在设置中对照能力和价格选择，或用 `foo app config set ai.model <服务商>/<模型>`。
- `ask` 边生成边输出，`--json` 在结束后输出完整的消息，包括用量和费用。`--file` 可以重复使用，图片支持 PNG、JPEG、GIF 和 WebP，其他文件按 UTF-8 文本发送。全部内容不能超过约 12 MB。
- **用量**：设置中列出最近 30 天各个模型的请求数、token、缓存命中率和估算的费用。只保存数字，不含内容，也不含中途取消的请求。
- 按 Ctrl-C 或调用方退出时，请求随之中止。`--timeout <秒>` 限定总的时间。

启用时会下载 [Bun](#bun)，用来运行 [pi-ai](https://docs.earendil.com/pi/latest/ai)。这个程序只在有请求时运行，空闲 5 分钟后退出。请求会使用“系统设置”中的 HTTP 和 HTTPS 代理，不支持 SOCKS 代理和自动代理配置。

### 对话与工具

`foo ai stream` 从标准输入读取完整的对话，每行输出一个 JSON 事件，适合聊天和工具调用：

```bash
foo ai stream <<'JSON'
{
  "context": {
    "systemPrompt": "你是天气助手",
    "messages": [{ "role": "user", "content": "北京冷吗？" }],
    "tools": [{
      "name": "weather", "description": "查询天气",
      "parameters": { "type": "object", "properties": { "city": { "type": "string" } }, "required": ["city"] }
    }]
  },
  "options": { "reasoning": "low" },
  "timeout": 60
}
JSON
```

- `model`、`systemPrompt`、`tools`、`options` 和 `timeout`（秒）可以省略。`options` 可用 `reasoning`、`maxTokens`、`temperature`、`sessionId`、`toolChoice` 和 `cacheRetention`。
- 文字在 `text_delta` 事件的 `delta` 中。最后一个事件是 `done`，`message` 为完整的消息；出错时是 `error`，退出码为 1。
- `done` 的 `reason` 为 `toolUse` 时，由调用方执行工具，再把这条消息和每个调用的 `{"role": "toolResult", "toolCallId": "…", "toolName": "…", "content": "…"}` 加入 `messages`，重新发送。
- `message.usage` 是这次请求的用量：`input`（不含缓存）、`output`（含思考）、`reasoning`、`cacheRead`、`cacheWrite`、`totalTokens` 和 `cost`（美元）。缓存命中率为 `cacheRead / (input + cacheRead + cacheWrite)`。
- 出错时，`--json` 和插件接口的 `error` 可能带有 `reason`：`contextOverflow` 表示对话超出了上下文窗口，`temporary` 表示可以稍后重试。没有时，重试多半仍会失败。
- 事件和消息的格式与 pi-ai 相同，只是事件不含 `partial`，`toolcall_start` 另有 `id` 和 `name`。

## 插件

插件是一个由 Foo 保持运行的程序，可以提供：

| | |
|---|---|
| 指令 | 由你从搜索、快捷键或 Foo 的面板启动，例如打开一个窗口，或拷贝一段文字 |
| 窗口 | 由 Foo 显示的页面 |
| 状态栏图标 | 点按后在图标下方显示页面，或打开菜单 |
| 接口 | 供脚本和 AI 代理用 `foo plugin call` 调用 |

在“设置 › 插件”的“市场”中安装，再打开开关，也可以用[别的方式安装](#安装和更新)。插件随 Foo 启动和退出，意外退出时自动重启，期间窗口和图标都保留。

- **窗口**：右上角的按钮可以重新载入页面、切换浅色和深色、让窗口保持在其他应用前面，后两项和窗口的位置会记住。打开的窗口也会列在搜索中。插件的窗口可以像其他应用的窗口一样截图和录屏，Foo 自己的其他窗口不会出现在其中。
- **状态栏图标**：再次点按图标、点按别处或按 Esc 就收起，页面一直保留。在右键菜单中选择“在窗口中显示”，就改用可以移动、可以调整大小的窗口；还可以重新载入、保持打开（窗口为置顶）、切换浅色和深色。状态栏放不下时 macOS 会隐藏图标。
- **指令**：出现在搜索和“设置 › 键盘快捷键”中，插件也可以把它放进 Foo 的面板。

插件以你的身份运行，请只启用你信任的。启用只能在设置窗口中操作，没有对应的命令，确认框会列出要运行的命令和权限。命令、权限或所在文件夹改变后，需要重新启用。插件的程序不会获得 Foo 的录屏、麦克风等系统权限。

插件可以申请使用 Foo 的截图、录屏、提问、AI 模型等功能。启用时会逐条说明影响，同意后不再询问，所以请特别留意截图和录屏。能修改插件文件的程序也能用到这些权限。

### 安装和更新

| 方式 | 结果 |
|---|---|
| “设置 › 插件 › 市场”，或 `foo plugin install timer` | 从插件源复制，可以更新 |
| `foo plugin install ./timer` | 链接到这个文件夹，适合正在编写的插件 |
| `foo plugin install ./timer.zip`，或 `https` 地址 | 复制其中的内容，不检查更新 |
| 把文件夹或 zip 文件拖到“设置 › 插件” | 与上面两行相同 |

```bash
foo plugin search 截图                # 在所有源中查找，省略文字时列出全部
foo plugin install timer --source "Foo 官方插件"
foo plugin update                     # 更新未启用的插件；已启用的由你在设置窗口中更新
foo plugin uninstall timer            # 保留插件的数据
```

- **安装后不会运行**，要由你启用。所需的其他插件会从同一个源一并安装，启用时在一个确认框中列出全部命令和权限。
- **更新**：每天检查一次，只询问已安装插件所在的源，可以在“设置 › 插件”中关闭。更新由你点按，确认框会列出新的权限和会因此停止的插件。新版本无法启动时会恢复旧版本。
- **不兼容时**：插件写明了它为哪个版本的 Foo 编写、需要哪些插件。Foo 或其他插件更新后不再满足时，它不会启动，设置窗口、面板和 `foo plugin status` 会说明原因。条件恢复后自动运行，不必重新启用。
- **文件被改动时**：从源或 zip 文件安装的插件是只读的，每次启动前都会核对。与安装时不同就不运行，可以在“更多”菜单中重新安装。

**插件源**只能在“市场 › 管理…”中添加和删除，因为源决定了会运行什么程序。除了官方源，还可以添加：

- **文件夹**：其中每个子文件夹是一个插件，适合维护自己的插件。安装时会复制一份，提高 `plugin.json` 中的 `version` 后出现更新。
- **网址**：一个 `index.json` 的 `https` 地址，格式见 `foo plugin guide`。官方源的仓库 `foo-plugins` 可以生成它，复制这个仓库就能建立自己的源。

### 调用插件

```bash
foo plugin list                           # 已启用的插件，以及它们的接口和指令
foo plugin call counter add '{"by": 2}'   # 参数为 JSON，- 表示标准输入
foo plugin call counter get --timeout 10
foo plugin run counter open               # 运行指令，这里是打开窗口
foo plugin run timer now                  # 指令返回的文字写到标准输出
```

参数有误时退出码为 64，插件出错时为 1。

### 编写插件

可以让 AI 代理只用命令行编写插件：让它先阅读 `foo plugin guide`。

```bash
foo plugin guide                # 开发指引，包括完整的示例
foo plugin types > foo.d.ts     # Foo 提供的全部类型
foo plugin try ./counter        # 不经过 Foo，在终端中运行，列出它注册的内容
foo plugin install ./counter    # 检查 plugin.json，并链接到这个文件夹；不会启用
foo plugin status               # 所有插件的状态和问题
foo plugin restart counter      # 重新读取插件的文件并重新启动
foo plugin log counter          # 插件写到标准输出和标准错误的内容
```

完整的例子见 [counter](examples/plugins/counter)（窗口、指令和接口）、[timer](examples/plugins/timer)（状态栏图标和菜单）和 [ask](examples/plugins/ask)（自己的服务器和 AI 模型）。它们用 TypeScript 编写，由 Foo 的 [Bun](#bun) 运行。文件夹中要有 `plugin.json`，只说明插件是谁、怎样启动、需要哪些权限：

```json
{
  "id": "counter",
  "name": "计数器",
  "version": "3.0.0",
  "description": "数数，并演示窗口、指令和接口",
  "symbol": "number",
  "command": ["bun", "main.ts"],
  "requires": { "foo": "0.6.0" }
}
```

- `id`、`name` 和 `command` 必填。`id` 只能包含小写字母、数字、点和连字符。
- `command` 在插件的文件夹中运行，不经过 shell；程序按终端中的 `PATH` 查找，`./` 开头时从文件夹中查找。
- 程序写成 `bun` 时使用 Foo 的 Bun，不需要用户安装，所有人用的都是同一个版本。要使用自己的 Bun，请写完整的路径。
- `version` 写成 `1.2.0` 或 `1.2.0-beta.1`。`symbol` 是 SF Symbols 的名称。
- `requires` 写明插件是按什么编写的：`foo` 是当时的 Foo 版本，其余是所需的插件和版本，例如 `"ocr": "1.1.0"` 表示 2.0.0 之前的 1.1.0 或更高版本。放入插件源时，`version` 和 `requires.foo` 必填。
- `permissions` 列出插件要使用的 Foo 功能，见[使用 Foo 的功能](#使用-foo-的功能)。

其余都由程序注册和创建：

```ts
import { foo } from "foo"; // 由 Foo 提供，不需要安装

let count = 0;

foo.command({
  id: "open",
  title: "计数器",
  inPanel: true,
  run: () => foo.window({ id: "main", file: "ui/index.html", width: 420, height: 320 }),
});

foo.interface({
  name: "add",
  description: "增加计数",
  arguments: { by: { type: "integer", description: "增加多少，可以是负数", default: 1 } },
  run({ by }) {
    count += by;
    foo.send("count", count); // 页面用 foo.on("count", …) 接收
    return { count };
  },
});

foo.tray({
  id: "main",
  view: { file: "ui/index.html", width: 260, height: 210 },
  menu: [{ label: "清零", click: () => (count = 0) }],
});

await foo.ready();
```

- **注册**：随时可以增加、替换（同一个 `id` 或 `name`）和移除。启动后 30 秒内要调用 `foo.ready()`。
- **接口**：Foo 按 `arguments` 检查参数并填入默认值。抛出 `foo.Invalid` 表示调用方有误，其他错误表示插件出错。
- **页面**：`file` 是插件文件夹中的文件，页面可以读取它所在文件夹中的全部内容，因此请放在单独的文件夹中。页面用 `foo.invoke` 调用程序，用 `foo.on` 接收消息。
- **自己的服务器**：已有服务器或需要 WebSocket 的插件使用 `foo.serve`，页面用 `path` 代替 `file`。只有自己的页面能访问它。
- **数据**：保存在 `foo.dataFolder` 中，更新插件时不受影响。
- **其他语言**：`foo` 模块只是封装了一个协议，每行一个 JSON，见 `foo plugin guide`。
- **调试**：标准输出和标准错误写入日志。在页面上点按右键可以打开网页检查器。

### 使用 Foo 的功能

程序和页面都可以使用 Foo 的功能，名称与命令行相同，例如 `foo.ui.input()` 就是 `foo ui input`。在 `permissions` 中写明需要的权限：`tool.screenshot`、`tool.recording`、`ui`、`ai`、`plugin` 和 `app`。

```ts
const { text } = await foo.ui.input({ message: "分支名称" }); // "permissions": ["ui"]
const { path } = await foo.tool.screenshot.capture({ target: "area" });
for await (const event of foo.ai.stream({ context: { messages } }, { signal })) { … }
```

- 出错时抛出的错误带有 `code`：`invalidRequest`（参数有误）、`notAllowed`（没有权限）、`permissionDenied`（Foo 没有系统权限）、`cancelled`（用户取消）、`failed` 或 `unavailable`。
- 传入 `signal` 即可取消提问、框选或模型的回答。
- 嵌入页面的其他网站不能使用这些功能。

## Bun

AI 模型和用 TypeScript 编写的插件由 [Bun](https://bun.sh) 运行。第一次需要时，Foo 会从 GitHub 下载约 68 MB，并核对校验值和签名，之后共用这一份。它与你自己安装的 Bun 无关，也不会改动你的 `PATH`。

在“设置 › Bun”中可以查看版本、位置和正在使用它的功能，也可以提前下载；没有功能使用它时可以移除。

## 开发

需要 Xcode 27、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、[SwiftFormat](https://github.com/nicklockwood/SwiftFormat) 和 [Bun](https://bun.sh)。

```bash
make run      # 构建并打开开发版
make test     # 检查翻译和辅助程序，并运行单元测试
make e2e      # 通过命令行驱动开发版，检查生成的文件
make format
make install  # 构建 Release 版并复制到 /Applications
```

开发版（Foo Dev，`dev.semicoder.foo.debug`）与正式版的权限、设置和命令行互不影响，因此需要单独授权。开发版不检查更新。`make e2e` 要求开发版正在运行、已有录屏权限，并在“设置 › 命令行”中打开了全部开关；脚本会说明要测试 AI 模型和插件还需要什么。终端有辅助功能权限时，还会测试面板上的按钮。

```
App/                    应用外壳：菜单栏、面板、设置、引导、快捷指令
CLI/                    foo 命令的入口
Packages/FooKit/
  FooProtocol           命令行与应用之间的请求和 socket
  FooCore               模块协议、命令、设置、快捷键、权限，以及与辅助程序和插件通信的通道
  FooUI                 面板、提示等共用控件
  FooCLIKit             foo 的各个子命令
  CaptureEngine         屏幕捕捉、文字识别、视频与 GIF
  CaptureUI             选区、缩略图、最近项目
  Annotation            标注
  ImageStitching        长截图拼接
  ScreenshotTool        截图模块
  RecordingTool         录屏模块
  Launcher              应用与指令搜索
  RemoteUI              foo ui：供其他程序调用的界面
  Bun                   Bun 的下载、校验和设置，供下面两个模块使用
  Plugins               插件：程序、窗口、状态栏图标、指令、源、安装和更新、foo plugin
  AITool                AI 模型：账户、foo ai
  Updates               应用更新（Sparkle）
sidecar/                AI 模型的辅助程序（TypeScript，pi-ai），由 AITool 启动
sdk/                    插件使用的 foo 模块、它的类型和 foo plugin try（TypeScript）
examples/plugins/       插件示例
```

修改代码前请先看 [AGENTS.md](AGENTS.md) 中的约定，它同时供 AI 代理使用。

### 添加工具

实现 `FooModule`，并在 [AppDelegate](App/AppDelegate.swift) 中加入模块列表。模块提供的内容会自动出现在各处：

- `commands`：右键菜单、快捷键设置与搜索结果
- `panelSection`：面板中的分区
- `settingsPane`：设置窗口中的页面
- `register(with:settings:)`：命令行请求，以及 `foo app config` 可读写的设置

每个请求都用 `module` 和 `action` 声明所属的部分和名称，例如 `tool.screenshot.capture`，命令行、插件的 `foo` 模块和权限由此对应。新工具在 [APIModule](Packages/FooKit/Sources/FooProtocol/APIModule.swift) 中加一个 `tool.<名称>`，并放在 `foo tool <名称>` 下，再把类型写进 [foo.d.ts](sdk/foo.d.ts)。`auditDetail` 会写入调用记录，不要包含用户的内容。

需要运行 TypeScript 的模块依赖 `Bun`：在 [AppDelegate](App/AppDelegate.swift) 中传入 `bun.runtime`，启动程序前调用 `executable()` 取得路径（缺少时会先下载），并用 `addUser` 说明谁在使用，设置窗口会显示出来。

界面文字以英文为键，用 `tr("…")` 书写；`scripts/strings.py` 检查是否缺少中文翻译。

### 更新 Bun 和 pi-ai

- **pi-ai**：修改 [sidecar/package.json](sidecar/package.json) 中的版本，在 `sidecar` 中运行 `bun install`，再运行 `make test`。
- **Bun**：修改 [bun.json](Packages/FooKit/Sources/Bun/Resources/bun.json) 中的 `version`、`url`、`sha256` 和 `size`，SHA-256 见 Bun 发布页的 `SHASUMS256.txt`。用户更新 Foo 后，下次使用时会重新下载。

### 提交日志

采用 [Conventional Commits](https://www.conventionalcommits.org/zh-hans/v1.0.0/)，用英文书写：

```
<类型>(<范围>): <标题>

<正文：为什么改，以及从代码中看不出的取舍>

Refs #1
```

例如 `feat(launcher): search apps by pinyin`、`fix(screenshot): hide the panel before capturing`。

- **类型**：`feat` 新功能，`fix` 修复，`perf` 性能，`refactor` 不改变行为的重构，`style` 格式，`test` 测试，`docs` 文档，`build` 构建与发布脚本，`chore` 其他。
- **标题**：祈使句，小写开头，不加句号，整行不超过 72 个字符。
- **不兼容变更**：在冒号前加 `!`，例如 `feat(cli)!: …`，并在末尾用 `BREAKING CHANGE: …` 说明影响，写更新说明时据此查找。
- **发布**：`chore(release): 0.3.0`。
- 一次提交只做一件事。涉及多个模块时，写最能说明目的的那个；没有合适的就省略范围。

| 范围 | 对应 |
|---|---|
| `app` | App：菜单栏、面板、设置、引导、快捷指令 |
| `cli` | CLI、FooCLIKit、FooProtocol，以及命令行的开关和调用记录 |
| `core` | FooCore，包括与辅助程序和插件通信的通道 |
| `ui` | FooUI |
| `capture` | CaptureEngine、CaptureUI |
| `annotation` | Annotation |
| `stitching` | ImageStitching |
| `screenshot` | ScreenshotTool |
| `recording` | RecordingTool |
| `launcher` | Launcher |
| `remote-ui` | RemoteUI，即 `foo ui` |
| `bun` | Bun |
| `plugins` | Plugins、sdk 和插件示例 |
| `ai` | AITool 和 sidecar，即 `foo ai` |
| `updates` | Updates |

### 发布新版本

1. 在 [project.yml](project.yml) 中提高 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`。更新时比较的是后者，每次发布都必须增加。
2. 在 `releases/<版本>.md` 中写更新说明，它会显示在更新窗口和 GitHub 上。
3. 运行 `make e2e`，然后以 `chore(release): <版本>` 提交并推送 `main`。
4. `make dist` 运行单元测试，构建、签名并公证安装包，结果在 `build/release/<版本>/`，此时尚未公开。
5. `make publish` 推送标签并公开 Release，用户随后就能下载和更新。中断后可以重新运行。

发布用的 Mac 需要 Developer ID 证书，以及钥匙串中的两项：

- 公证凭据：`xcrun notarytool store-credentials foo-notary --team-id 947ZA68N2J`
- 更新签名私钥：Sparkle `generate_keys` 的账户 `dev.semicoder.foo`。请另外备份；丢失后，已安装的 Foo 将无法再更新。

## 限制

- 按键显示只用于屏幕和区域录制，不用于单个窗口。
- 画面持续变化的页面（视频、视差滚动）可能无法拼成长截图；Foo 会提示并保留已拼好的部分。
- 安装或更新系统后，第一次识别文字要等系统准备模型，可能需要一分钟。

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

启用时会从 GitHub 下载约 68 MB 的 [Bun](https://bun.sh)，用来运行 [pi-ai](https://docs.earendil.com/pi/latest/ai)。它与你自己安装的 Bun 无关，只在有请求时运行，空闲 5 分钟后退出。请求会使用“系统设置”中的 HTTP 和 HTTPS 代理，不支持 SOCKS 代理和自动代理配置。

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

插件可以用任何语言编写，由下面几部分组成，每一部分都可以省略：

| 部分 | 内容 |
|---|---|
| 服务 | 在后台运行的程序。它的接口供脚本和 AI 代理用 `foo plugin call` 调用 |
| 视图 | 由 Foo 显示的页面，来自服务或静态文件。可以打开为窗口，也可以常驻状态栏，有自己的图标 |
| 指令 | 由你在搜索中或用快捷键运行的操作：一行 shell 命令，或服务的一个接口 |

用 `foo plugin install <文件夹>` 添加，或在“设置 › 插件”中点按“在访达中显示”，把插件的文件夹（或指向它的符号链接）放进去，再打开开关。启用后，服务随 Foo 启动和退出，意外退出时自动重启。

- **窗口**：从菜单栏面板、右键菜单、搜索或自定的快捷键打开，关闭后页面随之结束。右上角的按钮可以重新载入页面、切换浅色和深色、让窗口保持在其他应用前面，后两项会按视图记住。插件的窗口可以像其他应用的窗口一样截图和录屏，Foo 自己的其他窗口不会出现在其中。
- **状态栏**：点按图标打开或隐藏，页面一直保留。插件可以选择在图标下方的面板中显示，点按别处或按 Esc 就隐藏；也可以选择可移动、可调整大小的窗口。右键菜单中的“在窗口中显示”可以更改，还可以重新载入、保持打开（窗口为置顶）、切换浅色和深色。状态栏放不下时 macOS 会隐藏图标，这时仍可从面板、搜索或快捷键打开。
- **指令**：出现在搜索和“设置 › 键盘快捷键”中。

插件以你的身份运行，请只启用你信任的。启用只能在设置窗口中操作，没有对应的命令，确认框会逐条列出要运行的命令。这些命令、`permissions` 或所在文件夹改变后，需要重新启用。插件的程序不会获得 Foo 的录屏、麦克风等系统权限。

插件可以申请使用 Foo 的截图、录屏、提问、AI 模型等功能。启用时会逐条说明影响，同意后不再询问，所以请特别留意截图和录屏。能修改插件文件的程序也能用到这些权限。

### 调用插件

```bash
foo plugin list                           # 已启用的插件，以及它们的接口、指令和视图
foo plugin call counter add '{"by": 2}'   # 参数为 JSON，- 表示标准输入
foo plugin call counter get --timeout 10
foo plugin run timer now                  # 运行指令，并输出结果
foo plugin open counter main              # 打开视图，省略名称时打开第一个
foo plugin menubar timer main --title 5   # 更改状态栏中的图标和文字
```

插件的回答写到标准输出；插件认为参数有误时退出码为 64，插件出错时为 1。

### 编写插件

可以让 AI 代理只用命令行编写插件：让它先阅读 `foo plugin guide`。

```bash
foo plugin guide              # 开发指引，包括完整的示例、测试方法和 Foo 的全部接口
foo plugin install ./counter  # 检查 plugin.json，并链接到这个文件夹；不会启用
foo plugin status             # 所有插件的状态和问题
foo plugin restart counter    # 重新读取插件的文件并重新启动
foo plugin log counter        # 插件写到标准输出和标准错误的内容
```

完整的例子见 [counter](examples/plugins/counter)、使用 AI 模型的 [ask](examples/plugins/ask) 和没有服务的状态栏倒计时 [timer](examples/plugins/timer)。前两个用 TypeScript 编写，需要自行安装 [Bun](https://bun.sh)。文件夹中要有 `plugin.json`：

```json
{
  "id": "counter",
  "name": "计数器",
  "version": "2.0.0",
  "symbol": "number",
  "service": {
    "command": ["bun", "server.ts"],
    "interfaces": [
      {
        "name": "add",
        "path": "/api/add",
        "description": "增加计数",
        "arguments": [
          { "name": "by", "type": "integer", "description": "增加多少，可以是负数", "default": 1 }
        ]
      }
    ]
  },
  "views": [
    { "id": "main", "path": "/", "width": 420, "height": 320 },
    { "id": "help", "title": "说明", "menubar": "panel", "file": "ui/index.html" }
  ],
  "commands": [
    { "id": "increase", "title": "计数加一", "interface": "add", "output": "toast" },
    { "id": "today", "title": "拷贝日期", "run": "date +%F", "output": "copy" }
  ]
}
```

- `id` 和 `name` 必填，`id` 只能包含小写字母、数字、点和连字符。`service`、`views`、`commands` 至少要有一个。
- `symbol` 是 SF Symbols 的名称。
- `permissions` 列出插件要使用的 Foo 功能，见[使用 Foo 的功能](#使用-foo-的功能)。
- `service.command` 在插件的文件夹中运行，不经过 shell；程序按终端中的 `PATH` 查找，`./` 开头时从文件夹中查找。
- `arguments` 列出接口的参数，显示在 `foo plugin list` 中。`name` 和 `type` 必填，`type` 为 `string`、`integer`、`number`、`boolean`、`array`、`object` 或 `any`（可以是多种类型）；`required`、`description`、`values`（允许的值）和 `default` 可以省略。
- `views`：`path` 是服务中的地址，`file` 是插件文件夹中的静态文件，二选一。填写 `menubar` 后视图有自己的状态栏图标，页面常驻：`panel` 固定在图标下方，点按别处就隐藏；`window` 是可以移动和调整大小的窗口。用户可以在图标的右键菜单中更改。省略时在普通窗口中打开，关闭后页面随之结束。
- `commands`：`run` 是一行 shell 命令，`interface` 是服务的一个接口，二选一。`output` 决定怎样处理结果：默认的 `none` 不处理，`toast` 短暂显示，`copy` 拷贝。

服务启动后要在 30 秒内监听 `127.0.0.1` 上由 `PORT` 指定的端口，收到 `SIGTERM` 后在 5 秒内退出。Foo 只传入少量环境变量，其中包括：

| 环境变量 | 用途 |
|---|---|
| `PORT` | 要监听的端口，通常每次相同 |
| `FOO_PLUGIN_SECRET` | 每次启动时随机生成的密钥 |
| `FOO_PLUGIN_DATA` | 保存数据的文件夹，更新插件时不受影响 |
| `FOO_URL`、`FOO_TOKEN` | Foo 的接口地址和 token，只在声明了 `permissions` 或 `views` 时提供 |

- **检查密钥**：本机的任何程序和网页都能向这个端口发送请求。Foo 的请求都带有 Cookie `foo_secret=<密钥>`，服务应拒绝没有它的请求。
- **接口**：收到 `POST` 请求，正文是调用方传入的 JSON。Foo 不会按 `arguments` 检查它，由服务自己检查。返回 2xx 和文本表示成功，4xx 表示参数有误，其他表示出错，此时正文作为错误信息显示。要返回文件时，请写入文件并返回路径。
- **指令**：`run` 在插件的文件夹中运行，环境变量与服务相同，但没有 `PORT` 和 `FOO_PLUGIN_SECRET`。标准输出是结果，标准错误写入日志，退出码不是 0 即为出错。
- **静态页面**：不需要服务，也不占用端口。可以读取 `file` 所在文件夹中的全部内容，因此请把页面放在单独的文件夹中。Vite 等工具生成的文件可以直接使用。
- **服务的页面**：地址是 `http://localhost:<端口>`，Cookie 不会发往 `127.0.0.1`。
- **所有页面**：不可见时，窗口中的页面几乎停止运行，状态栏中的页面的定时器约每秒一次。用户可以切换浅色和深色，页面用 `color-scheme: light dark` 和 `prefers-color-scheme` 即可跟随。指向其他网站的链接在默认浏览器中打开。页面不能使用麦克风和摄像头，也不能下载文件。在页面上点按右键可以打开网页检查器。
- **调试**：标准输出和标准错误写入日志。查看日志和修改后的重新启动，也可以在“设置 › 插件”中操作。

### 使用 Foo 的功能

插件的服务、指令和静态页面通过 HTTP 调用 Foo。在 `permissions` 中写明需要的权限，它们与命令行的各部分对应：`tool.screenshot`、`tool.recording`、`ui`、`ai`、`plugin` 和 `app`。使用自己的接口、指令和视图不需要权限。

```ts
// "permissions": ["ui"]
const response = await fetch(`${process.env.FOO_URL}/ui/input`, {
  method: "POST",
  headers: { Authorization: `Bearer ${process.env.FOO_TOKEN}` },
  body: JSON.stringify({ message: "分支名称" }),
});
const { text } = await response.json();
```

- 地址与命令对应，例如 `POST /tool/screenshot/windows`、`/tool/recording/stop`、`/ai/complete`。`foo plugin guide` 以 TypeScript 类型列出全部接口，并附有可以直接复制的代码。
- 请求和回答都是 JSON。出错时回答 `{"error": {"code": "…", "message": "…"}}`，状态码为 400（参数有误）、401（token 无效）、403（没有权限）、404（没有这个地址）、409（用户取消）、500（失败）或 503（不可用）。
- `/ai/stream` 每行回答一个事件，与 `foo ai stream` 相同；`/ai/complete` 在结束后回答完整的消息。
- 断开连接即可取消。
- 接口只在需要它的插件运行时监听 `127.0.0.1`，端口和 token 每次启动都不同，插件停止后失效。网页不能调用，服务提供的页面请由服务转发。
- 静态页面从 `window.foo.url` 和 `window.foo.token` 得到地址和 token，请求由 Foo 直接处理，不经过端口。这个 token 只在该页面中有效。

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
  FooCore               模块协议、命令、设置、快捷键、权限，以及插件调用的 HTTP 接口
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
  Plugins               插件：后台服务、视图、指令、foo plugin
  AITool                AI 模型：账户、Bun 的下载、foo ai
  Updates               应用更新（Sparkle）
sidecar/                AI 模型的辅助程序（TypeScript，pi-ai），由 AITool 启动
examples/plugins/       插件示例
```

修改代码前请先看 [AGENTS.md](AGENTS.md) 中的约定，它同时供 AI 代理使用。

### 添加工具

实现 `FooModule`，并在 [AppDelegate](App/AppDelegate.swift) 中加入模块列表。模块提供的内容会自动出现在各处：

- `commands`：右键菜单、快捷键设置与搜索结果
- `panelSection`：面板中的分区
- `settingsPane`：设置窗口中的页面
- `register(with:settings:)`：命令行请求，以及 `foo app config` 可读写的设置

每个请求都用 `module` 和 `action` 声明所属的部分和名称，例如 `tool.screenshot.capture`，命令行、插件接口和权限由此对应。新工具在 [APIModule](Packages/FooKit/Sources/FooProtocol/APIModule.swift) 中加一个 `tool.<名称>`，并放在 `foo tool <名称>` 下，再把接口写进 [PluginGuide](Packages/FooKit/Sources/FooCLIKit/PluginGuide.swift)。`auditDetail` 会写入调用记录，不要包含用户的内容。

界面文字以英文为键，用 `tr("…")` 书写；`scripts/strings.py` 检查是否缺少中文翻译。

### 更新 Bun 和 pi-ai

- **pi-ai**：修改 [sidecar/package.json](sidecar/package.json) 中的版本，在 `sidecar` 中运行 `bun install`，再运行 `make test`。
- **Bun**：修改 [sidecar/runtime.json](sidecar/runtime.json) 中的 `version`、`url`、`sha256` 和 `size`，SHA-256 见 Bun 发布页的 `SHASUMS256.txt`。用户更新 Foo 后，下次使用时会重新下载。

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
| `core` | FooCore，包括供插件调用的 HTTP 接口 |
| `ui` | FooUI |
| `capture` | CaptureEngine、CaptureUI |
| `annotation` | Annotation |
| `stitching` | ImageStitching |
| `screenshot` | ScreenshotTool |
| `recording` | RecordingTool |
| `launcher` | Launcher |
| `remote-ui` | RemoteUI，即 `foo ui` |
| `plugins` | Plugins 和插件示例 |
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

# AGENTS.md

Foo 是 macOS 27 的菜单栏工具箱，附带命令行工具 `foo`。功能、模块结构、添加工具的方法和发布步骤见 [README](README.md)，这里只写修改代码时要遵守的约定。

## 兼容性

**1.0 之前允许破坏性变更。** 直接选择更好的设计，不为旧的命令、协议、设置或数据格式保留兼容层和迁移代码，也不必为此单独征求同意。

破坏性变更要在提交日志中标明（见下文），并写进 `releases/<版本>.md`，让用户升级后知道该改什么。

## 构建与检查

```bash
make build    # 构建开发版
make run      # 构建并重新打开开发版
make test     # 检查翻译和辅助程序，并运行单元测试
make e2e      # 通过命令行驱动正在运行的开发版，前提见 README
make format   # SwiftFormat
```

- 提交前运行 `make format` 和 `make test`；改动命令行、截图或录屏时再运行 `make e2e`。
- 只用开发版（Foo Dev，`dev.semicoder.foo.debug`）测试。`make install` 会替换正在使用的正式版，`make publish` 会公开发布，只在用户要求时运行。
- `Foo.xcodeproj`、`App/Info.plist` 和 `App/Foo.entitlements` 由 [project.yml](project.yml) 生成，不要直接修改。

## 代码

- `FooProtocol` 由应用和命令行共用，不依赖 AppKit。`CaptureEngine` 和 `ImageStitching` 不含界面。
- 有界面的模块默认在主 actor 上运行（见 [Package.swift](Packages/FooKit/Package.swift)），需要在别处运行的类型标 `nonisolated`。
- 代码、注释和提交日志用英文，README、更新说明和本文件用中文。注释说明原因，不复述代码。
- Swift 以外的代码优先使用 TypeScript 和 Bun，例如辅助程序和插件示例，由 `make test` 检查类型。
- 界面文字写成 `tr("English")`，并补上简体中文翻译；`foo` 命令的文字用 `text("English", "中文")`。

## 命令行与 HTTP 接口

- 命令、接口地址和权限是同一棵树：`tool.screenshot.capture` 属于 `tool.screenshot`，即 `foo tool screenshot` 和 `POST /v1/tool/screenshot/capture`。每个请求用 `module` 和 `action` 声明，只属于一个模块。
- 内置工具放在 `foo tool <工具>` 下，供其他程序调用的界面放在 `foo ui <种类>` 下（由 `RemoteUI` 实现），不另开顶层命令。
- 命令行只按模块开关，对所有程序一视同仁，不区分调用方。插件只能使用 `permissions` 中的模块，与命令行的开关无关。是否允许只由 `RemoteRouter` 判断，`foo -h` 隐藏命令只是为了简洁。
- 命令行的总开关和模块开关只能在设置窗口中修改。不要为此增加命令、接口或 `foo app config` 设置，否则调用方可以给自己提权。能看到屏幕、录音或产生费用的新模块默认关闭。
- 请求的 JSON 是公开的格式。省略的字段取默认值，取值由应用检查，不要只在命令行中检查，因为插件不经过命令行。增加或修改接口时，同时更新 `foo plugin guide` 中的 TypeScript 类型。
- HTTP 接口只监听 `127.0.0.1`，只在需要它的插件运行时打开；先检查 token 再读取正文，拒绝带 `Origin` 的请求。不要增加 CORS 头，否则网页可以调用。静态视图不经过它：请求由 `PluginSite` 直接交给 `PluginAPI`，token 只在该页面中有效，HTTP 接口不接受。
- `targetPlugin` 说明命令针对哪个插件，插件对自己使用时不需要 `plugin` 权限。只为插件本来就能做到的事提供它，不要用于 `install`、`restart` 和 `log`。
- `auditDetail` 会写入调用记录，不要包含用户的内容，例如提问、回答、识别出的文字、设置的值、与 AI 模型的对话，以及插件的参数和结果。

## AI 模型

- 启用 AI、账户和服务器地址只能在设置窗口中修改。不要为此增加命令、接口或 `foo app config` 设置：能改地址的调用方可以拿到用户的 API key。
- `foo ai stream` 和 `/v1/ai/*` 只接受白名单中的选项（[request.ts](sidecar/src/request.ts)）。不要加入 `headers`、`env`、`apiKey` 等能改变请求去向或身份的选项，也不要接受模型对象，原因同上。
- 辅助程序只通过标准输入和输出与 Foo 通信，自己不监听端口。凭据保存在钥匙串中，辅助程序需要时才向 Foo 索取，不要写入文件、环境变量或日志。
- 用量记录（`AIUsage`）只保存数字、日期和模型名称，不要加入调用方或对话的内容。
- 辅助程序返回的错误信息用 `text("English", "中文")` 书写。

## 插件

- Foo 提供插槽，插件在 `plugin.json` 中填写，一个字段对应一种。增加一种时，在 `PluginManifest` 中声明，实现 `PluginSlot`，并在 `PluginsModule` 中登记；不要为此修改 `PluginStore` 和其他插槽。不认识的字段要报错。
- 插件的程序、用户的 shell 和 AI 辅助程序都通过 `SidecarProcess` 启动，不要改用 `Process`：普通子进程会获得 Foo 的录屏、麦克风等系统权限。
- 启用插件只能在设置窗口中操作。不要为此增加命令、接口或 `foo app config` 设置，否则调用方可以让 Foo 运行任意程序。`foo plugin install` 只添加，不启用；用户同意的是 `PluginManifest.programs` 中的全部命令、`permissions` 和文件夹，其中之一改变后要重新询问。新的插槽如果会运行程序，要把它加入 `programs`，确认框由此逐条列出。
- 插件的约定（`plugin.json`、环境变量、接口、页面）改变时，同时更新 `foo plugin guide`（[PluginGuide.swift](Packages/FooKit/Sources/FooCLIKit/PluginGuide.swift)，中英文两份）、README 和示例。
- 用户的同意保存在钥匙串中，不要移到文件或 `UserDefaults`：其他程序可以改写它们，悄悄启用有截图权限的插件。
- `permissions` 可以包含所有模块。增加模块时，在 [PluginPermission.swift](Packages/FooKit/Sources/Plugins/PluginPermission.swift) 中说明它允许插件做什么，这段文字会显示在启用时的确认框中。
- 静态视图只能读取 `file` 所在文件夹中的内容，解析符号链接后再检查。`window.foo` 只注入主框架，否则嵌入的网站可以得到 token。
- 状态栏视图的页面要一直放在面板或窗口中，并定时唤醒（见 `PluginMenuBarIcon`），否则 macOS 会把隐藏的页面挂起几十秒。一个页面只能有一个 `WebView`，再建一个会崩溃，换到另一种形态时要移动原来的视图。
- 插件的 token 由 `PluginAPI` 在每次启动时生成，只存在内存中，不要写入文件或日志。插件提问时，面板上显示插件自己的名称，不接受它填写的来源。

## 提交日志

标题写成 `<类型>(<范围>): <标题>`，不要只写一句话。类型和范围见 [README](README.md#提交日志)；新增模块时，同时在那张表中加上范围。

破坏性变更在冒号前加 `!`，并在末尾用 `BREAKING CHANGE: …` 说明影响：

```
feat(launcher)!: remove `foo search`

BREAKING CHANGE: `foo search` is gone. Use `open -a` to start an app.
```

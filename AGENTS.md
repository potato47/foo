# AGENTS.md

Foo 是 macOS 27 上的个人插件平台，自带截图、录屏等工具和命令行工具 `foo`。模块结构、添加工具的方法和发布步骤见 [CONTRIBUTING](CONTRIBUTING.md)，这里只写修改代码时要遵守的约定。

## 兼容性

**1.0 之前允许破坏性变更。** 直接选择更好的设计，不为旧的命令、协议、设置或数据格式保留兼容层和迁移代码，也不必为此单独征求同意。

破坏性变更要在提交日志中标明（见下文），并写进 `releases/<版本>.md`，让用户升级后知道该改什么。

## 构建与检查

```bash
make build    # 构建开发版
make run      # 构建并重新打开开发版
make test     # 检查翻译和 TypeScript，并运行单元测试
make e2e      # 通过命令行驱动正在运行的开发版，前提见 CONTRIBUTING
make format   # 格式化 Swift 和 TypeScript
make lint     # 检查 TypeScript，并修正能自动修正的问题
```

- 提交前运行 `make format` 和 `make test`；改动命令行、截图或录屏时再运行 `make e2e`。
- 只用开发版（Foo Dev，`dev.semicoder.foo.debug`）测试。`make install` 会替换正在使用的正式版，`make publish` 会公开发布，只在用户要求时运行。
- `Foo.xcodeproj`、`App/Info.plist` 和 `App/Foo.entitlements` 由 [project.yml](project.yml) 生成，不要直接修改。

## 代码

- `FooProtocol` 由应用和命令行共用，不依赖 AppKit。`CaptureEngine` 和 `ImageStitching` 不含界面。
- 有界面的模块默认在主 actor 上运行（见 [Package.swift](Packages/FooKit/Package.swift)），需要在别处运行的类型标 `nonisolated`。
- 代码、注释和提交日志用英文，README、CONTRIBUTING、更新说明和本文件用中文。README 只写定位、安装和上手，不写详细用法。注释说明原因，不复述代码。
- Swift 以外的代码优先使用 TypeScript 和 Bun，例如辅助程序、`sdk` 和插件示例。
- TypeScript 只用 Bun 自带的 `bun fmt`、`bun lint`、`bun check` 和 `bun test`，由 `make` 调用，不要引入 ESLint、Prettier 或 `tsc`。规则用默认值，[bunfig.toml](bunfig.toml) 只关闭确实不适合的规则，并写明原因。lint 的警告也算不通过；只有一处例外时，只忽略那一行。
- 界面文字写成 `tr("English")`，并补上简体中文翻译；`foo` 命令的文字用 `text("English", "中文")`。

## 命令行与插件的接口

- 命令、插件的 `foo` 模块和权限是同一棵树：`tool.screenshot.capture` 属于 `tool.screenshot`，即 `foo tool screenshot` 和 `foo.tool.screenshot.capture()`。每个请求用 `module` 和 `action` 声明，只属于一个模块。
- 内置工具放在 `foo tool <工具>` 下，供其他程序调用的界面放在 `foo ui <种类>` 下（由 `RemoteUI` 实现），不另开顶层命令。
- 命令行只按模块开关，对所有程序一视同仁，不区分调用方。插件只能使用 `permissions` 中的模块，与命令行的开关无关。是否允许只由 `RemoteRouter` 判断，`foo -h` 隐藏命令只是为了简洁。
- 命令行的总开关和模块开关只能在设置窗口中修改。不要为此增加命令、接口或 `foo app config` 设置，否则调用方可以给自己提权。能看到屏幕、录音或产生费用的新模块默认关闭。
- 请求的 JSON 是公开的格式。省略的字段取默认值，取值由应用检查，不要只在命令行中检查，因为插件不经过命令行。增加或修改时，同时更新 [foo.d.ts](sdk/foo.d.ts) 和 [api.ts](sdk/src/api.ts)，由 `make test` 比较。
- 不要为 Foo 的功能开端口。插件的程序走自己的通道（描述符 3 和 4）；文件页面的请求由 `PluginSite` 直接交给 `PluginAPI`，token 只在该页面中有效。
- `auditDetail` 会写入调用记录，不要包含用户的内容，例如提问、回答、识别出的文字、设置的值、与 AI 模型的对话，以及插件的参数和结果。

## AI 模型

- 启用 AI、账户和服务器地址只能在设置窗口中修改。不要为此增加命令、接口或 `foo app config` 设置：能改地址的调用方可以拿到用户的 API key。
- `foo ai stream` 和插件的 `foo.ai` 只接受白名单中的选项（[request.ts](sidecar/src/request.ts)）。不要加入 `headers`、`env`、`apiKey` 等能改变请求去向或身份的选项，也不要接受模型对象，原因同上。
- 辅助程序只通过描述符 3 和 4 与 Foo 通信（见 `SidecarConnection`），自己不监听端口；标准输出和标准错误写入日志。凭据保存在钥匙串中，辅助程序需要时才向 Foo 索取，不要写入文件、环境变量或日志。
- 用量记录（`AIUsage`）只保存数字、日期和模型名称，不要加入调用方或对话的内容。
- 辅助程序返回的错误信息用 `text("English", "中文")` 书写。

## Bun

- 需要 Bun 的模块都使用 `BunRuntime`，不要自己下载，也不要查找用户安装的 Bun。每次启动前调用 `executable()`，它会检查签名：其他程序可以改写那个文件夹，而辅助程序会拿到 API key。
- 不要为更换 Bun 的路径、版本或下载地址增加设置、命令或接口，原因同上。

## 插件

- `plugin.json` 只写 Foo 在启动程序之前必须知道的内容：是谁、怎样启动、需要什么权限。其余由程序注册（`PluginOffers`）或创建（`PluginHost`），不要为窗口、图标等增加字段。不认识的字段要报错。
- 增加一种能力时，在 `sdk/src/foo.ts` 中加一个方法，在 `foo.d.ts` 中写明类型，再由 `PluginOffers` 或 `PluginHost` 处理。注册的内容不能带来新的权限，程序也不能在运行时申请权限。
- 程序重启期间，注册的内容、窗口和页面都要保留，`ready` 之后才移除没有再次注册的。需要等程序回答的界面操作（菜单、关闭窗口）要限时，超时后按没有插件时处理。
- 插件的程序、用户的 shell 和 AI 辅助程序都通过 `SidecarProcess` 启动，不要改用 `Process`：普通子进程会获得 Foo 的录屏、麦克风等系统权限。
- `requires` 写的是编写时的版本，兼容范围由 `PluginCompatibility` 决定。插件接口有破坏性变更时，把其中的 `oldest` 提高到这个版本，旧插件就会说明原因而不启动；其他时候不要提高。不满足时保留用户的同意，不要当作停用。
- 插件源只能在设置窗口中添加和删除，列表和每个插件的来源保存在钥匙串中。不要为此增加命令、接口或 `foo app config` 设置：源决定了会运行什么程序。
- 依赖和更新只从插件原来的源获取，不要去别的源查找，那里的同名插件可能是另一个。更新只能向前，因为数据不会回退。
- 命令行不能替换已启用插件的文件，只能打开设置窗口：本地源的文件夹任何程序都能改写，否则调用方可以借用用户已经同意的权限。
- 复制的插件每次启动前核对摘要（`PluginPackage.digest`）。改变安装过程时，保持“全部成功，或者什么都不留下”，并且不移动或删除用户自己的文件夹。
- 启用插件只能在设置窗口中操作。不要为此增加命令、接口或 `foo app config` 设置，否则调用方可以让 Foo 运行任意程序。`foo plugin install` 只添加，不启用；用户同意的是 `command`、`permissions` 和文件夹，其中之一改变后要重新询问。
- 插件的约定（`plugin.json`、`foo` 模块、通道、页面）改变时，同时更新 `foo.d.ts`、`foo plugin guide`（[PluginGuide.swift](Packages/FooKit/Sources/FooCLIKit/PluginGuide.swift)，中英文两份）和示例。
- 用户的同意保存在钥匙串中，不要移到文件或 `UserDefaults`：其他程序可以改写它们，悄悄启用有截图权限的插件。
- `permissions` 可以包含所有模块。增加模块时，在 [PluginPermission.swift](Packages/FooKit/Sources/Plugins/PluginPermission.swift) 中说明它允许插件做什么，这段文字会显示在启用时的确认框中。
- 文件页面只能读取 `file` 所在文件夹中的内容，解析符号链接后再检查。`window.foo` 只注入主框架，否则嵌入的网站可以得到 token。
- 图标的页面要一直放在面板或窗口中，并定时唤醒（见 `PluginPage`），否则 macOS 会把隐藏的页面挂起几十秒。一个页面只能有一个 `WebView`，再建一个会崩溃，换到另一种形态时要移动原来的视图。
- 页面的 token 和插件服务器的密钥每次重新生成，只存在内存中，不要写入文件或日志。插件提问时，面板上显示插件自己的名称，不接受它填写的来源。
- `foo plugin try` 以终端的身份运行，不经过 Foo，因此不需要同意。不要让它使用 Foo 的功能。

## 提交日志

标题写成 `<类型>(<范围>): <标题>`，不要只写一句话。类型和范围见 [CONTRIBUTING](CONTRIBUTING.md#提交日志)；新增模块时，同时在那张表中加上范围。

破坏性变更在冒号前加 `!`，并在末尾用 `BREAKING CHANGE: …` 说明影响：

```
feat(launcher)!: remove `foo search`

BREAKING CHANGE: `foo search` is gone. Use `open -a` to start an app.
```

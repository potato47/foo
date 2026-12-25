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

## 命令行

- 供其他程序调用的界面都放在 `foo ui <种类>` 下，由 `RemoteUI` 模块实现，不另开顶层命令。
- 每个请求用 `scope` 声明所需的权限。是否允许只由 `RemoteRouter` 判断，`foo -h` 隐藏命令只是为了简洁。
- 授权和 token 只能在设置窗口中修改。不要为此增加命令或 `foo config` 设置，否则调用方可以给自己提权。
- `auditDetail` 会写入调用记录，不要包含用户的内容，例如提问、回答、搜索词、识别出的文字、设置的值、与 AI 模型的对话，以及插件的参数和结果。

## AI 模型

- 启用 AI、账户和服务器地址只能在设置窗口中修改。不要为此增加命令或 `foo config` 设置：能改地址的调用方可以拿到用户的 API key。
- `foo ai stream` 只接受白名单中的选项（[request.ts](sidecar/src/request.ts)）。不要加入 `headers`、`env`、`apiKey` 等能改变请求去向或身份的选项，也不要接受模型对象，原因同上。
- 辅助程序只通过标准输入和输出与 Foo 通信，不监听端口。凭据保存在钥匙串中，辅助程序需要时才向 Foo 索取，不要写入文件、环境变量或日志。
- 辅助程序返回的错误信息用 `text("English", "中文")` 书写。

## 插件

- 插件的程序、用户的 shell 和 AI 辅助程序都通过 `SidecarProcess` 启动，不要改用 `Process`：普通子进程会获得 Foo 的录屏、麦克风等系统权限。
- 启用插件只能在设置窗口中操作。不要为此增加命令或 `foo config` 设置，否则调用方可以让 Foo 运行任意程序。`foo plugin install` 只添加，不启用；用户同意的是特定的 `command`、`permissions` 和文件夹，其中之一改变后要重新询问。
- 插件的约定（`plugin.json`、环境变量、接口、页面）改变时，同时更新 `foo plugin guide`（[PluginGuide.swift](Packages/FooKit/Sources/FooCLIKit/PluginGuide.swift)，中英文两份）、README 和示例。
- 每个插件有自己的权限 `plugin:<id>`，不要合并成一个，否则新插件会自动授予已有的 token。
- `permissions` 中的权限由 Foo 在每次启动插件时以临时 token 授予，只存在内存中。增加可用的权限时，要在启用时的确认框中说明它的影响。

## 提交日志

标题写成 `<类型>(<范围>): <标题>`，不要只写一句话。类型和范围见 [README](README.md#提交日志)；新增模块时，同时在那张表中加上范围。

破坏性变更在冒号前加 `!`，并在末尾用 `BREAKING CHANGE: …` 说明影响：

```
feat(cli)!: limit commands by caller

BREAKING CHANGE: without a token, only `foo ui` and `foo status` are allowed.
```

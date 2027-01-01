# 参与开发

修改代码前请先看 [AGENTS.md](AGENTS.md) 中的约定，它同时供 AI 代理使用。

需要 Xcode 27、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、[SwiftFormat](https://github.com/nicklockwood/SwiftFormat) 和 [Bun](https://bun.sh)。

```bash
make run      # 构建并打开开发版
make test     # 检查翻译和 TypeScript，并运行单元测试
make e2e      # 通过命令行驱动开发版，检查生成的文件
make format   # 格式化 Swift 和 TypeScript
make lint     # 检查 TypeScript，并修正能自动修正的问题
make install  # 构建 Release 版并复制到 /Applications
```

开发版（Foo Dev，`dev.semicoder.foo.debug`）与正式版的权限、设置和命令行互不影响，因此需要单独授权。开发版不检查更新。`make e2e` 要求开发版正在运行、已有录屏权限，并在“设置 › 命令行”中打开了全部开关；脚本会说明要测试 AI 模型和插件还需要什么。终端有辅助功能权限时，还会测试面板上的按钮。

## 模块结构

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
  PreviewTool           预览窗口：图片、音视频、代码、文档和文件夹
  SpeechTool            朗读模块：使用系统的音色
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

## 添加工具

实现 `FooModule`，并在 [AppDelegate](App/AppDelegate.swift) 中加入模块列表。模块提供的内容会自动出现在各处：

- `commands`：右键菜单、快捷键设置、搜索结果，以及面板中可供用户挑选的指令；设置 `isInPanel` 的默认就在面板中
- `panelOptions(for:)`：指令在面板中的选项，例如录屏的范围和声音
- `panelStatus`：面板顶部的卡片，只在有事情进行时显示，例如正在录屏
- `panelSection`：指令下方的卡片，只用来显示内容，例如最近项目
- `settingsPane`：设置窗口中的页面
- `register(with:settings:)`：命令行请求，以及 `foo app config` 可读写的设置

每个请求都用 `module` 和 `action` 声明所属的部分和名称，例如 `tool.screenshot.capture`，命令行、插件的 `foo` 模块和权限由此对应。新工具在 [APIModule](Packages/FooKit/Sources/FooProtocol/APIModule.swift) 中加一个 `tool.<名称>`，并放在 `foo tool <名称>` 下，再把类型写进 [foo.d.ts](sdk/foo.d.ts)。`auditDetail` 会写入调用记录，不要包含用户的内容。

需要运行 TypeScript 的模块依赖 `Bun`：在 [AppDelegate](App/AppDelegate.swift) 中传入 `bun.runtime`，启动程序前调用 `executable()` 取得路径（缺少时会先下载），并用 `addUser` 说明谁在使用，设置窗口会显示出来。

界面文字以英文为键，用 `tr("…")` 书写；`scripts/strings.py` 检查是否缺少中文翻译。

## 更新 Bun 和 pi-ai

- **pi-ai**：修改 [sidecar/package.json](sidecar/package.json) 中的版本，在 `sidecar` 中运行 `bun install`，再运行 `make test`。
- **Bun**：修改 [bun.json](Packages/FooKit/Sources/Bun/Resources/bun.json) 中的 `version`、`url`、`sha256` 和 `size`，SHA-256 见 Bun 发布页的 `SHASUMS256.txt`。用户更新 Foo 后，下次使用时会重新下载。开发用的 Bun 要是同一个版本，否则 `make test`、`make format` 和 `make lint` 会报错。新版本可能改变格式和规则，更新后先运行 `make format` 和 `make lint`。

## 提交日志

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
| `preview` | PreviewTool |
| `speech` | SpeechTool |
| `launcher` | Launcher |
| `remote-ui` | RemoteUI，即 `foo ui` |
| `bun` | Bun |
| `plugins` | Plugins、sdk 和插件示例 |
| `ai` | AITool 和 sidecar，即 `foo ai` |
| `updates` | Updates |

## 发布新版本

1. 在 [project.yml](project.yml) 中提高 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`。更新时比较的是后者，每次发布都必须增加。
2. 在 `releases/<版本>.md` 中写更新说明，它会显示在更新窗口和 GitHub 上。
3. 运行 `make e2e`，然后以 `chore(release): <版本>` 提交并推送 `main`。
4. `make dist` 运行单元测试，构建、签名并公证安装包，再为前 3 个已发布的版本生成增量包，结果在 `build/release/<版本>/`，此时尚未公开。更旧的版本更新时下载完整的安装包。
5. `make publish` 推送标签并公开 Release，用户随后就能下载和更新。中断后可以重新运行。

发布用的 Mac 需要 Developer ID 证书，以及钥匙串中的两项：

- 公证凭据：`xcrun notarytool store-credentials foo-notary --team-id 947ZA68N2J`
- 更新签名私钥：Sparkle `generate_keys` 的账户 `dev.semicoder.foo`。请另外备份；丢失后，已安装的 Foo 将无法再更新。

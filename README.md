# Foo

常驻 macOS 菜单栏的个人工具箱。目前包含截图和录屏，所有功能都能从命令行调用；以后的工具（例如文件搜索）以模块形式加入。

需要 macOS 27 和 Apple 芯片。界面支持简体中文与英文，外观可跟随系统或固定为浅色、深色。

## 安装

```bash
make install
```

这会构建 Release 版并复制到 `/Applications`。首次打开时按引导授予“录屏与系统录音”权限。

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
| ⌥⌘2 | 显示面板 |
| ⌥⌘3 | 截取屏幕 |
| ⌥⌘4 | 截取区域 |
| ⌥⌘5 | 截取窗口 |
| ⌥⌘6 | 开始或停止录屏 |

- **截图**：标注、贴图、文字识别、长截图、取色与放大镜。
- **录屏**：屏幕、窗口或区域；系统声音与麦克风；暂停；显示点击和按键；裁剪并导出 MP4、MOV、GIF。

选区时：拖动框选，点按选中窗口；方向键移动 1 点，加 ⇧ 移动 10 点；C 拷贝指针处的颜色；回车完成，Esc 取消。

## 命令行

在“设置 › 命令行”中启用并安装。启用后，以你的身份运行的任何程序都能通过 Foo 截屏，所以默认关闭。

```bash
foo capture area --copy                                  # 框选并拷贝
foo capture area --rect 0,0,800,600 -o corner.png        # 指定区域
foo capture window --window 1234 --format jpeg -o - > w.jpg
foo capture scroll -o page.png                           # 长截图
foo ocr receipt.png
foo record start screen --system-audio --duration 10 -o demo.mov
foo export demo.mov demo.gif --from 1 --to 4 --width 640
foo config set appearance.mode dark
```

`foo help <命令>` 列出全部选项，多数命令支持 `--json`。结果写到标准输出，提示写到标准错误。

| 退出码 | 含义 |
|---|---|
| 0 | 成功 |
| 1 | 失败 |
| 3 | 用户取消 |
| 4 | 缺少权限 |
| 5 | 无法连接 Foo |
| 64 | 参数错误 |

## 开发

需要 Xcode 27、[XcodeGen](https://github.com/yonaskolb/XcodeGen) 和 [SwiftFormat](https://github.com/nicklockwood/SwiftFormat)。

```bash
make run      # 构建并打开开发版
make test     # 检查翻译并运行单元测试
make e2e      # 通过命令行驱动开发版，检查生成的文件
make format
```

开发版（Foo Dev，`dev.semicoder.foo.debug`）与正式版的权限、设置和命令行互不影响，因此需要单独授权。`make e2e` 要求开发版正在运行、已有录屏权限并已启用命令行。

```
App/                    应用外壳：菜单栏、面板、设置、引导、快捷指令
CLI/                    foo 命令的入口
Packages/FooKit/
  FooProtocol           命令行与应用之间的请求和 socket
  FooCore               模块协议、命令、设置、快捷键、权限
  FooUI                 面板、提示等共用控件
  FooCLIKit             foo 的各个子命令
  CaptureEngine         屏幕捕捉、文字识别、视频与 GIF
  CaptureUI             选区、缩略图、最近项目
  Annotation            标注
  ImageStitching        长截图拼接
  ScreenshotTool        截图模块
  RecordingTool         录屏模块
```

### 添加工具

实现 `FooModule`，并在 [AppDelegate](App/AppDelegate.swift) 中加入模块列表。模块提供的内容会自动出现在各处：

- `commands`：面板、右键菜单与快捷键设置
- `panelSection`：面板中的分区
- `settingsPane`：设置窗口中的页面
- `register(with:settings:)`：命令行请求，以及 `foo config` 可读写的设置

界面文字以英文为键，用 `tr("…")` 书写；`scripts/strings.py` 检查是否缺少中文翻译。

## 限制

- 按键显示只用于屏幕和区域录制，不用于单个窗口。
- 画面持续变化的页面（视频、视差滚动）可能无法拼成长截图；Foo 会提示并保留已拼好的部分。
- 安装或更新系统后，第一次识别文字要等系统准备模型，可能需要一分钟。

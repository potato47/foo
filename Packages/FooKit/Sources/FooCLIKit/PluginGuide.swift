/// Everything that somebody needs to write a plugin, for people and for AI agents.
///
/// Part of the tool, so that it always describes this version of Foo. The types
/// are in `sdk/foo.d.ts`, see `foo plugin types`.
enum PluginGuide {
    static var text: String {
        FooCLIKit.text(english, chinese)
    }

    static let manifest = #"""
    {
      "id": "notes",
      "name": "Notes",
      "version": "1.0.0",
      "description": "Keeps short notes in the menu bar",
      "symbol": "note.text",
      "command": ["bun", "main.ts"],
      "permissions": ["ui"],
      "requires": { "foo": "0.6.0" }
    }
    """#

    static let program = #"""
    import { foo } from "foo";

    const file = Bun.file(`${foo.dataFolder}/notes.json`);
    const notes: string[] = (await file.exists()) ? await file.json() : [];

    // An icon in the menu bar. A click shows the page below it.
    const tray = foo.tray({
      id: "main",
      title: `${notes.length}`,
      view: { file: "ui/index.html", width: 320, height: 240 },
    });

    async function add(text: string) {
      notes.push(text);
      await Bun.write(file, JSON.stringify(notes));
      tray.set({ title: `${notes.length}` });
      foo.send("notes", notes); // The page shows them.
      return { count: notes.length };
    }

    // For the user, in the search of Foo and with a shortcut.
    foo.command({
      id: "new",
      title: "New note",
      async run() {
        const { text } = await foo.ui.input({ message: "New note" }); // Needs the permission "ui".
        await add(text);
        return { toast: "Saved" };
      },
    });

    // For scripts and AI agents: foo plugin call notes add '{"text": "Milk"}'
    foo.interface({
      name: "add",
      description: "Adds a note",
      arguments: { text: { type: "string", required: true, description: "The note" } },
      run({ text }) {
        if (!text.trim()) throw new foo.Invalid("text is empty");
        return add(text);
      },
    });

    // Only for the page.
    foo.handle("list", () => notes);

    await foo.ready();
    """#

    static let page = #"""
    <!doctype html><meta charset="utf-8"><title>Notes</title>
    <style>:root { color-scheme: light dark; font: 14px system-ui }</style>
    <button id="button">Add</button> <ul id="list"></ul>
    <script type="module">
      const item = (note) => Object.assign(document.createElement("li"), { textContent: note });
      const show = (notes) => list.replaceChildren(...notes.map(item));
      foo.on("notes", show);
      show(await foo.invoke("list"));
      button.onclick = async () => {
        const answer = await foo.ui.input({ message: "New note" }).catch(() => null); // The user may cancel.
        if (answer?.text) await foo.invoke("add", { text: answer.text });
      };
    </script>
    """#

    private static let english = #"""
    # Writing a plugin for Foo

    A plugin is a folder with a `plugin.json` and a program that Foo keeps running. The JSON only says who the plugin is, how
    to start it and what it may use of Foo. Everything else happens in the program:

    - It says **what it answers**: commands for the user, interfaces for scripts and AI agents, functions for its pages.
    - It creates **what it shows**: windows and icons in the menu bar, whenever it wants to.

    ## Steps

    1. Create a folder in the project of the user, not inside the folder of Foo. Write `plugin.json`, the program and its
       pages. `foo plugin types > foo.d.ts` writes the types of everything that Foo offers. **Read them**: this guide
       explains only what they do not say.
    2. `foo plugin try <folder>` runs the program without Foo and lists what it registers. Add
       `--call <interface> '<json>'` or `--run <command>` to try one of them.
    3. `foo plugin install <folder>` checks `plugin.json` and links the folder to Foo.
    4. Ask the user to turn the plugin on in Foo › Settings › Plugins. There is no command for this, and there is
       no way around it. `foo app settings plugins` opens the page.
    5. `foo plugin status` shows whether it runs, and `foo plugin log <id>` what it has written to its output.
    6. After a change, run `foo plugin restart <id>`. It also loads pages from files again, and fails if the program ends
       before it is ready.
    7. `foo plugin list <id>` shows what the plugin offers, `foo plugin call <id> <interface> '<json>'` calls an interface, and
       `foo plugin run <id> <command>` runs a command, for example one that opens a window.

    Exit status 6 means that a part of `foo` is not open to the command line. Ask the user to turn it on in
    Foo › Settings › Command Line instead of trying something else. `foo app status` shows what is open.

    ## Example

    `plugin.json`:

    ```json
    \#(manifest)
    ```

    `main.ts`, for [Bun](https://bun.sh):

    ```ts
    \#(program)
    ```

    `ui/index.html`:

    ```html
    \#(page)
    ```

    ## plugin.json

    - `id` (required): lowercase letters, digits, dots and hyphens, up to 64 characters. Do not change it later: the
      data, the port and the permissions belong to it.
    - `name` (required): shown to the user.
    - `command` (required): the program and its arguments. It runs in the folder of the plugin and without a shell.
      `bun` is the Bun of Foo, which the user does not have to install. Any other program is looked up in the PATH of the
      user's shell, or in the folder if it begins with `./`.
    - `version`: like `1.2.0` or `1.2.0-beta.1`. A new major version tells others that something has changed for them.
    - `description`: one sentence, for those who do not know the plugin yet. `symbol`: a name from SF Symbols.
    - `permissions`: what the plugin may use of Foo, see “Using Foo”. Ask only for what you need. The program cannot ask for
      more while it runs.
    - `requires`: what the plugin was made for. `foo` is the version of Foo that you use now, see `foo --version`. The others
      are plugins with their version: `{ "foo": "0.6.0", "ocr": "1.1.0" }` works with 1.1.0 and everything later before 2.0.0
      (before 1.0, only with the same minor version). While something is missing, the plugin does not start, and Foo tells
      the user why. This is not a permission: to call another plugin, it also needs `plugin`.
    - Other members are mistakes.

    The user agrees to `command`, `permissions` and the folder. When one of them changes, the user has to turn the plugin on
    again.

    ## The program

    - Prefer TypeScript and Bun, and programs without dependencies. Foo downloads Bun when the first plugin needs it, and
      installs nothing else.
    - `import { foo } from "foo"` works without installing anything. When you bundle the program, leave it out with
      `external: ["foo"]`. In Node, use `const { foo } = await import(process.env.FOO_SDK)`.
    - Register what belongs to the plugin, then `await foo.ready()`. It has to come within 30 seconds, and fails when Foo has
      refused something. You can still add, replace and `remove()` things later.
    - Everything has a name of its own, `id` or `name`. Registering the same name again replaces it. Keep the names: shortcuts,
      the places of windows and other choices of the user belong to them.
    - Keep data in `foo.dataFolder`, and never in the folder of the plugin: it is read-only for those who install it from a
      source, and a plugin with changed files does not start.
    - Foo passes on only a few variables of the environment, such as HOME, PATH and LANG.
    - Standard output and standard error go to the log. Do not write private data there.
    - When Foo ends the program, `foo.onStop` has 5 seconds. Foo ends the whole process group.
    - After a crash, Foo starts the program again up to 5 times. Icons, commands, open windows and their pages stay in the
      meantime. What the program does not register again goes when it is ready.
    - The program does not have the permissions of Foo, such as Screen Recording. Use the functions of Foo instead.

    ## Sharing

    - `foo plugin install` also takes a zip file or its `https` address, such as the one that GitHub offers for a repository.
      Foo copies the content. It may be inside of one folder.
    - A **source** offers plugins with updates. The user adds it in Foo › Settings › Plugins, and there is no command for it.
      Either choose a folder that contains a folder for each plugin, or the address of an `index.json`.
    - In a source, `version` and `requires.foo` are required. Foo copies the plugin, and only a higher `version` is an update.
    - Links may only lead to files of the plugin itself, by a relative path. A zip file has at most 100 MB.
    - What a plugin needs is installed from the same source together with it.

    ```json
    { "format": 1, "name": "My plugins", "plugins": [{ "id": "notes", "homepage": "https://…", "versions": [
      { "manifest": { … }, "url": "notes-1.2.0.zip", "sha256": "…", "size": 18204 }
    ] }] }
    ```

    `manifest` is the whole `plugin.json`, exactly as in the zip file, and `url` may be relative to the index.

    ## Commands, interfaces and functions

    - `foo.command`: the user starts it from the search, with a shortcut, or from the panel of Foo, where `inPanel` puts it
      from the start. It takes no arguments; ask with `foo.ui.input` and the like. `{ copy }` copies a text, `{ toast }`
      shows it for a moment, and a string is only for `foo plugin run`. The user sees an error. A command runs only once
      at a time.
    - `foo.interface`: `foo plugin call` starts it, and `foo plugin list <id>` shows its `description` and `arguments`, which are
      all that a caller knows. Foo checks the arguments and fills in the defaults. Answer with JSON, at most 4 MB. To return
      a file, write it and return its path.
    - `foo.handle`: only the own pages can start it, with `foo.invoke`. They can start interfaces as well.
    - `throw new foo.Invalid("…")` when the caller is wrong (exit status 64). Any other error is a failure of the plugin
      (exit status 1).
    - `signal` ends the work when nobody waits for it any longer. Foo has no time limit of its own. AI agents often stop a
      command after a few minutes, so for longer work return an id at once, and offer a second interface for its state.

    ## Windows

    `foo.window({ id, file, … })` creates a window and shows it. There is only one for each `id`: calling it again shows the
    same window with the new options, so a command can simply call it.

    - By default, it is a normal window with a title bar that can be resized, and Foo gets an icon in the Dock. Change this
      with `frame`, `resizable` and `dock`. `hideOnBlur` is for windows that disappear with a click somewhere else.
    - `width` and `height` are the size of the page in points when the window opens for the first time. Later, it opens where
      and as large as the user has left it.
    - `hide()` keeps the page running, `close()` ends it. Use `onClose` with `event.preventDefault()` to hide the window
      instead, or to ask first. Call it before the first `await`. Foo closes the window anyway when the program does not answer within 2 seconds.
    - `show: false` loads the page without showing it.

    ## Icons in the menu bar

    `foo.tray({ id, … })` creates an icon. Say what it has, and Foo does the rest:

    - `view`: a page that a click shows below the icon. It loads with the icon and always runs. A click somewhere else or Escape
      hides it. With a right click, the user can move it into a window that can be resized, so the page has to work in
      any size. `detached: true` begins with the window.
    - `menu`: for a right click, or for every click when there is nothing else. Use a function when it changes, which Foo asks
      each time. It has one second to answer.
    - `onClick`: instead of `view`, when you want to do something else.
    - `tray.set({ title, symbol, menu })` changes only what you give. Send it only when something has changed. `title` has one
      line with at most 40 characters, but keep it much shorter: when the menu bar is full, macOS hides icons. So also
      offer a command that calls `tray.show()`.

    ## Pages

    `file` is a page in the folder of the plugin. It has `window.foo`:

    - `foo.invoke(name, arguments)` runs a function or an interface of the program and waits until the program is ready.
    - `foo.on(name, listener)` gets what the program sends with `foo.send(name, data)`. A page that loads later has missed
      it, so ask for the state first.
    - `foo.ui`, `foo.ai` and the rest are the same as in the program. In TypeScript: `declare const foo: import("foo").Page`.
    - It works only in the page itself, not in a frame and not in a page of a server.
    - The page reaches everything in the folder of `file` and below it, also as `/…`, and nothing outside of it. Put it into a
      folder of its own, not beside secrets. What a tool like Vite builds works as it is.

    For all pages:

    - Use the font `system-ui` and support light and dark mode with `color-scheme: light dark`. The user can switch between
      them in the title bar or in the menu of the icon, so the page does not need a button of its own.
    - `<title>` becomes the title of the window. `localStorage` works, and belongs to all pages of the plugin.
    - Links to other sites open in the browser. Downloads, the camera and the microphone are not available.
    - The user can reload with ⌘R or in the menu of the icon, and open the web inspector with a right click.
    - Escape hides a panel unless the page calls `preventDefault()`.

    **While nobody sees the page**, `requestAnimationFrame` stops. The page of an icon and a hidden window go on with timers
    about once a second; in a window that is covered or minimized, they can stop for up to a minute. Keep the state in
    the program. For something that changes each second, use an interval of 500 ms and calculate with `Date.now()`, never by
    counting.

    ## A server of your own

    Only for programs that already have one, or that need WebSockets. `await foo.serve({ fetch, websocket })` starts `Bun.serve`
    on the port that Foo has chosen, and lets only the pages of the plugin through. Use `path` instead of `file` for its
    pages. They have no `window.foo`, and fetch from the server with relative addresses.

    Without Bun, `foo.port()` returns the port and a secret. Listen only on 127.0.0.1, and refuse every request without the
    cookie `foo_secret=<secret>`, also for WebSockets: any program and any website can send requests to a local port.

    ## Using Foo

    `foo.tool`, `foo.ui`, `foo.ai`, `foo.plugin` and `foo.app` have the same names as in the command line:
    `foo.ui.input({ message })` is `foo ui input`. Name what you need in `permissions`:

    | Permission | Allows |
    |---|---|
    | `tool.screenshot` | Take screenshots, read text on the screen or in images, pick colors |
    | `tool.recording` | Record the screen and sound, convert videos |
    | `tool.preview` | Show files and folders to the user in a window |
    | `tool.speech` | Read text aloud |
    | `ui` | Show messages and ask questions in a panel above all windows |
    | `ai` | Use the AI models that the user has set up, without a key |
    | `plugin` | Call and manage other plugins |
    | `app` | Read and change the settings of Foo |

    This does not depend on what is open to the command line. A plugin needs no permission for its own windows, icons and
    interfaces.

    - Pass on `{ signal }` as the last argument, so that a question, a selection or the answer of a model ends with the call.
    - Leave the model out, so that the user can choose it. Requests may cost money, so send them only when the user has
      asked for something. Show the message of an error.
    - An agent sends the whole conversation each time. Add the messages of the model as they are: they contain signatures
      that some providers need, and an unchanged beginning comes from the cache. The rate of the cache is
      `cacheRead / (input + cacheRead + cacheWrite)`.
    - Shorten the conversation before `usage.totalTokens` gets close to `contextWindow` of the model, and when a request
      fails with the reason `contextOverflow`. After `temporary`, wait a little and try again, but not without end.

    ## Other languages

    The module `foo` only wraps a protocol: one JSON object per line, read from descriptor 3 and written to descriptor 4.

    ```
    {"id": 1, "method": "command.add", "params": {"id": "new", "title": "New note"}}
    {"id": 1, "result": null}      or  {"id": 1, "error": {"code": "invalidRequest", "message": "…"}}
    {"id": 1, "event": "…"}        before the answer, for `ai.stream`
    {"cancel": 1}
    ```

    Both sides send requests, and count their own numbers. End when descriptor 3 ends.

    - To Foo: `command.add`, `interface.add` (with `arguments` as a list with a `name` for each), `tray.add`,
      `command.remove`, `interface.remove` and `tray.remove` (with `id`), `tray.show`, `tray.hide`, `window.open`,
      `window.show`, `window.toggle`, `window.hide`, `window.close`, `window.set`, `send`, `port`, `ready`, and `request` with
      `{"name": "ui.input", "arguments": {…}}` for the functions of Foo.
    - From Foo: `command.run` with `id`, which answers with `{"text"?, "output"?: "copy" | "toast"}`, `interface.run` and
      `page.invoke` with `name` and `arguments`, `tray.menu`, `tray.click`, `menu.click` and `window.closing`.

    The code of the module is in `Foo.app/Contents/Resources/sdk/foo/index.js`.
    """#

    private static let chinese = #"""
    # 编写 Foo 插件

    插件是一个文件夹，包含 `plugin.json` 和一个由 Foo 保持运行的程序。JSON 只说明它是谁、怎样启动、可以使用 Foo 的哪些功能，
    其余都在程序里：

    - 注册**它响应什么**：给用户的指令、给脚本和 AI 代理的接口、给自己页面的函数。
    - 创建**它显示什么**：窗口和状态栏图标，什么时候创建由程序决定。

    ## 步骤

    1. 在用户的项目中新建文件夹，不要建在 Foo 的文件夹里。写好 `plugin.json`、程序和页面。`foo plugin types > foo.d.ts`
       输出 Foo 提供的全部类型。**请先阅读它**：本文只说明类型中看不出来的内容。
    2. `foo plugin try <文件夹>` 不经过 Foo 运行程序，列出它注册的内容。加上 `--call <接口> '<json>'` 或
       `--run <指令>` 可以试用其中一个。
    3. `foo plugin install <文件夹>` 检查 `plugin.json`，并把文件夹链接到 Foo。
    4. 请用户在 Foo ›“设置”›“插件”中启用。没有对应的命令，也不要设法绕过。可以用 `foo app settings plugins`
       打开这一页。
    5. `foo plugin status` 显示是否在运行，`foo plugin log <id>` 显示程序的输出。
    6. 修改后运行 `foo plugin restart <id>`，文件页面也会重新载入。程序在就绪之前退出时，这个命令会失败。
    7. `foo plugin list <id>` 列出插件提供的内容，`foo plugin call <id> <接口> '<json>'` 调用接口，
       `foo plugin run <id> <指令>` 运行指令，例如打开窗口的指令。

    退出码 6 表示 `foo` 的这一部分没有对命令行开放。此时请用户在 Foo ›“设置”›“命令行”中打开，不要改用别的办法。
    `foo app status` 显示已开放的部分。

    ## 示例

    `plugin.json`：

    ```json
    \#(manifest)
    ```

    `main.ts`，使用 [Bun](https://bun.sh)：

    ```ts
    \#(program)
    ```

    `ui/index.html`：

    ```html
    \#(page)
    ```

    ## plugin.json

    - `id`（必填）：小写字母、数字、点和连字符，最多 64 个字符。以后不要更改，数据、端口和权限都与它对应。
    - `name`（必填）：显示给用户的名称。
    - `command`（必填）：程序和它的参数，在插件的文件夹中运行，不经过 shell。`bun` 是 Foo 的 Bun，用户不需要安装；
      其他程序按用户 shell 的 PATH 查找，以 `./` 开头时在插件的文件夹中查找。
    - `version`：例如 `1.2.0` 或 `1.2.0-beta.1`。提高主版本号，表示依赖它的插件需要跟着修改。
    - `description`：一句话，给还不了解这个插件的人看。`symbol`：SF Symbols 的名称。
    - `permissions`：插件可以使用的 Foo 功能，见“使用 Foo 的功能”。只申请需要的权限，运行时不能再申请。
    - `requires`：插件是按什么编写的。`foo` 是你现在使用的 Foo 的版本，见 `foo --version`；其余是所需的插件和版本。
      `{ "foo": "0.6.0", "ocr": "1.1.0" }` 表示 1.1.0 以及 2.0.0 之前的更高版本都可以（1.0 之前，次版本号也要相同）。
      缺少什么时，插件不会启动，Foo 会告诉用户原因。它不是权限：调用其他插件还需要 `plugin`。
    - 写其他字段会报错。

    用户同意的是 `command`、`permissions` 和文件夹。其中之一更改后，用户需要重新启用插件。

    ## 程序

    - 优先使用 TypeScript 和 Bun，并且不使用依赖。第一个插件需要 Bun 时 Foo 会下载它，除此之外不会安装任何东西。
    - `import { foo } from "foo"` 不需要安装。打包程序时用 `external: ["foo"]` 排除它。在 Node 中使用
      `const { foo } = await import(process.env.FOO_SDK)`。
    - 先注册插件的内容，再 `await foo.ready()`。必须在 30 秒内完成，有内容被 Foo 拒绝时会失败。之后仍可以增加、替换和
      `remove()`。
    - 每一项都有自己的名称（`id` 或 `name`），再次注册同一个名称会替换它。名称不要更改：快捷键、窗口位置等用户的选择都与它对应。
    - 数据保存在 `foo.dataFolder` 中，不要写入插件自己的文件夹：从插件源安装后它是只读的，文件被改动的插件不会启动。
    - Foo 只传入少数环境变量，例如 HOME、PATH 和 LANG。
    - 标准输出和标准错误写入日志，不要输出隐私内容。
    - Foo 结束程序时，`foo.onStop` 有 5 秒时间。Foo 会结束整个进程组。
    - 程序意外退出后，Foo 最多重新启动 5 次。期间图标、指令、打开的窗口和页面都保留。程序就绪后，没有再次注册的内容会移除。
    - 程序没有 Foo 的系统权限，例如录屏。请使用 Foo 提供的功能。

    ## 分享

    - `foo plugin install` 也可以安装 zip 文件或它的 `https` 地址，例如 GitHub 仓库提供的下载地址。Foo 会复制其中的内容，
      外面可以多一层文件夹。
    - **插件源**提供可以更新的插件，由用户在 Foo ›“设置”›“插件”中添加，没有对应的命令。可以选择一个文件夹，其中每个子文件夹
      是一个插件；也可以填写 `index.json` 的地址。
    - 放入插件源时，`version` 和 `requires.foo` 必填。Foo 安装时会复制一份，只有提高 `version` 才算更新。
    - 符号链接只能用相对路径指向插件自己的文件。zip 文件最大 100 MB。
    - 插件所需的其他插件会从同一个源一并安装。

    ```json
    { "format": 1, "name": "我的插件", "plugins": [{ "id": "notes", "homepage": "https://…", "versions": [
      { "manifest": { … }, "url": "notes-1.2.0.zip", "sha256": "…", "size": 18204 }
    ] }] }
    ```

    `manifest` 是完整的 `plugin.json`，与 zip 文件中的一致；`url` 可以相对于索引的地址。

    ## 指令、接口和函数

    - `foo.command`：由用户从搜索或用快捷键启动，也可以由用户加到 Foo 的面板中，加上 `inPanel` 时默认就在。
      它没有参数，需要时用 `foo.ui.input` 等提问。`{ copy }` 复制文字，`{ toast }` 短暂显示，字符串只供 `foo plugin run` 使用。出错时用户会看到错误。同一条
      指令同时只运行一次。
    - `foo.interface`：由 `foo plugin call` 调用。`foo plugin list <id>` 显示它的 `description` 和 `arguments`，调用方
      只知道这些。Foo 检查参数并填入默认值。用 JSON 回答，最大 4 MB。要返回文件时，写入文件并返回路径。
    - `foo.handle`：只有自己的页面能用 `foo.invoke` 调用。页面也可以调用接口。
    - 调用方有误时 `throw new foo.Invalid("…")`（退出码 64）。其他错误都表示插件出错（退出码 1）。
    - 没有人再等待结果时，`signal` 会触发。Foo 本身不限时。AI 代理运行命令通常只等几分钟，更久的操作请立即返回一个 id，再提供
      一个查询状态的接口。

    ## 窗口

    `foo.window({ id, file, … })` 创建窗口并显示。同一个 `id` 只有一个窗口：再次调用时按新的选项显示原来的窗口，所以在指令中
    直接调用即可。

    - 默认是有标题栏、可以调整大小的普通窗口，Foo 会出现在程序坞中。用 `frame`、`resizable` 和 `dock` 更改。`hideOnBlur`
      用于点按别处就消失的窗口。
    - `width` 和 `height` 是首次打开时页面的大小，单位为点。之后按用户上次的位置和大小打开。
    - `hide()` 之后页面继续运行，`close()` 则结束页面。要改为隐藏或先询问，请使用 `onClose` 和 `event.preventDefault()`。
      `preventDefault()` 要在第一个 `await` 之前调用。程序 2 秒内没有回答时，Foo 会直接关闭窗口。
    - `show: false` 只载入页面，不显示窗口。

    ## 状态栏图标

    `foo.tray({ id, … })` 创建图标。只需说明它带什么，其余由 Foo 负责：

    - `view`：点按后显示在图标下方的页面。它与图标一起载入，并一直运行。点按别处或按 Esc 时收起。用户可以在右键菜单中把它移到
      可以调整大小的窗口里，所以页面要适应各种大小。`detached: true` 表示默认使用窗口。
    - `menu`：右键菜单；没有其他内容时，左键也打开它。内容会变化时请使用函数，每次打开时运行，须在 1 秒内回答。
    - `onClick`：需要做别的事情时，代替 `view`。
    - `tray.set({ title, symbol, menu })` 只更改给出的项，只在内容改变时调用。`title` 只能有一行，最多 40 个字符，但应尽量
      简短：状态栏放不下时，macOS 会隐藏图标。因此请另外提供一条调用 `tray.show()` 的指令。

    ## 页面

    `file` 是插件文件夹中的页面。它可以使用 `window.foo`：

    - `foo.invoke(名称, 参数)` 运行程序的函数或接口，程序还没有就绪时会等待。
    - `foo.on(名称, 处理)` 接收程序用 `foo.send(名称, 数据)` 发送的内容。之后才载入的页面收不到，所以请先读取一次当前状态。
    - `foo.ui`、`foo.ai` 等与程序中相同。使用 TypeScript 时写 `declare const foo: import("foo").Page`。
    - 只在页面本身中有效，嵌入的框架和服务器提供的页面都没有。
    - 页面可以读取 `file` 所在文件夹中的全部内容，也可以用 `/…` 开头的地址，但不能读取文件夹以外的内容。请把页面放在单独的
      文件夹中，不要与密钥等放在一起。Vite 等工具生成的文件可以直接使用。

    所有页面：

    - 使用 `system-ui` 字体，并用 `color-scheme: light dark` 支持浅色和深色模式。用户可以在标题栏或图标的菜单中切换，不必自己
      提供切换按钮。
    - `<title>` 是窗口的标题。可以使用 `localStorage`，插件的所有页面共用它。
    - 指向其他网站的链接在浏览器中打开。不能下载文件，也不能使用摄像头和麦克风。
    - 用户可以按 ⌘R 或用图标的菜单重新载入，点按右键打开网页检查器。
    - 按 Esc 收起面板，除非页面调用了 `preventDefault()`。

    **页面不可见时**，`requestAnimationFrame` 会停止。图标的页面和隐藏的窗口中，定时器约每秒一次；窗口被挡住或最小化时，可能停止
    长达一分钟。请把状态保存在程序中。需要每秒更新时，用 500 毫秒的间隔，并用 `Date.now()` 计算，不要靠累计次数。

    ## 自己的服务器

    只用于已经有服务器或需要 WebSocket 的程序。`await foo.serve({ fetch, websocket })` 在 Foo 选定的端口上启动
    `Bun.serve`，只允许插件自己的页面访问。它的页面用 `path` 代替 `file`，没有 `window.foo`，用相对地址请求服务器即可。

    不使用 Bun 时，`foo.port()` 返回端口和密钥。只监听 127.0.0.1，并拒绝所有没有 Cookie `foo_secret=<密钥>` 的请求，包括
    WebSocket：任何程序和网站都可以向本机端口发送请求。

    ## 使用 Foo 的功能

    `foo.tool`、`foo.ui`、`foo.ai`、`foo.plugin` 和 `foo.app` 与命令行同名：`foo.ui.input({ message })` 就是
    `foo ui input`。在 `permissions` 中写明需要的权限：

    | 权限 | 允许 |
    |---|---|
    | `tool.screenshot` | 截图、识别屏幕或图片中的文字、取色 |
    | `tool.recording` | 录制屏幕和声音、转换视频 |
    | `tool.preview` | 在窗口中向用户显示文件和文件夹 |
    | `tool.speech` | 朗读文本 |
    | `ui` | 在所有窗口上方显示提醒和提问 |
    | `ai` | 使用用户设置的 AI 模型，不需要 API key |
    | `plugin` | 调用和管理其他插件 |
    | `app` | 读取和修改 Foo 的设置 |

    它们与“设置”›“命令行”中的开关无关。插件使用自己的窗口、图标和接口不需要权限。

    - 把 `{ signal }` 作为最后一个参数传入，提问、框选或模型的回答就会随调用一起结束。
    - 不要指定模型，由用户选择默认模型。请求可能产生费用，只在用户需要时发送。出错时显示其中的错误信息。
    - agent 每次都要发送完整的对话。模型的消息要原样加入：其中有些服务商需要的签名，而且开头不变才能使用缓存。缓存命中率为
      `cacheRead / (input + cacheRead + cacheWrite)`。
    - 在 `usage.totalTokens` 接近模型的 `contextWindow` 之前，或请求以 `contextOverflow` 失败时，缩短对话。遇到 `temporary`
      时稍后重试，但要限制次数。

    ## 其他语言

    `foo` 模块只是封装了一个协议：每行一个 JSON 对象，从描述符 3 读取，写入描述符 4。

    ```
    {"id": 1, "method": "command.add", "params": {"id": "new", "title": "New note"}}
    {"id": 1, "result": null}      或  {"id": 1, "error": {"code": "invalidRequest", "message": "…"}}
    {"id": 1, "event": "…"}        在回答之前，用于 `ai.stream`
    {"cancel": 1}
    ```

    双方都可以发送请求，并各自编号。描述符 3 结束时，程序也应退出。

    - 发给 Foo：`command.add`、`interface.add`（`arguments` 是数组，每项带 `name`）、`tray.add`、`command.remove`、
      `interface.remove` 和 `tray.remove`（带 `id`）、`tray.show`、`tray.hide`、`window.open`、`window.show`、
      `window.toggle`、`window.hide`、`window.close`、`window.set`、`send`、`port`、`ready`，以及使用 Foo 功能的 `request`，
      内容为 `{"name": "ui.input", "arguments": {…}}`。
    - 来自 Foo：`command.run` 带 `id`，回答为 `{"text"?, "output"?: "copy" | "toast"}`；`interface.run` 和
      `page.invoke` 带 `name` 和 `arguments`；还有 `tray.menu`、`tray.click`、`menu.click` 和 `window.closing`。

    模块的代码在 `Foo.app/Contents/Resources/sdk/foo/index.js`。
    """#
}

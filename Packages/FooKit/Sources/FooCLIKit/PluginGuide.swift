/// Everything that somebody needs to write a plugin, for people and for AI agents.
///
/// Part of the tool, so that it always describes this version of Foo.
enum PluginGuide {
    static var text: String {
        FooCLIKit.text(english, chinese)
    }

    static let manifest = #"""
    {
      "id": "hello",
      "name": "Hello",
      "version": "1.0.0",
      "symbol": "hand.wave",
      "command": ["bun", "server.ts"],
      "page": { "path": "/", "width": 420, "height": 320 },
      "interfaces": [
        {
          "name": "greet",
          "path": "/api/greet",
          "description": "Greets somebody",
          "arguments": [
            { "name": "name", "type": "string", "required": true, "description": "Who to greet" }
          ]
        }
      ]
    }
    """#

    static let server = #"""
    const { PORT, FOO_PLUGIN_SECRET: secret } = process.env;
    if (!PORT || !secret) throw new Error("Start this from Foo.");

    const page = `<!doctype html><meta charset="utf-8"><title>Hello</title>
    <button onclick="greet()">Greet</button> <output id="answer"></output>
    <script>
      async function greet() {
        const response = await fetch("/api/greet", { method: "POST", body: JSON.stringify({ name: "Foo" }) });
        answer.textContent = (await response.json()).text;
      }
    </script>`;

    const server = Bun.serve({
      hostname: "127.0.0.1",
      port: Number(PORT),
      idleTimeout: 0, // Otherwise, Bun ends a request that takes longer than 10 seconds.
      async fetch(request) {
        const cookies = new Bun.CookieMap(request.headers.get("cookie") ?? "");
        if (cookies.get("foo_secret") !== secret) return new Response("Open this page in Foo.", { status: 403 });
        const { pathname } = new URL(request.url);
        if (request.method === "GET" && pathname === "/") {
          return new Response(page, { headers: { "Content-Type": "text/html; charset=utf-8" } });
        }
        if (request.method === "POST" && pathname === "/api/greet") {
          const body = (await request.json().catch(() => null)) as { name?: unknown } | null;
          if (typeof body?.name !== "string") return new Response("name must be a string", { status: 400 });
          return Response.json({ text: `Hello, ${body.name}!` });
        }
        return new Response("Not found", { status: 404 });
      },
    });

    console.log(`Listening on ${server.port}`);
    process.on("SIGTERM", () => process.exit(0));
    """#

    static let test = #"""
    # In the folder of the plugin, in the background
    PORT=38080 FOO_PLUGIN_SECRET=test FOO_PLUGIN_DATA="$(mktemp -d)" bun server.ts &

    curl -i http://127.0.0.1:38080/                                   # 403
    curl -i -b foo_secret=test http://127.0.0.1:38080/                # 200
    curl -i -b foo_secret=test -d '{"name":"Ann"}' http://127.0.0.1:38080/api/greet
    curl -i -b foo_secret=test -d '{}' http://127.0.0.1:38080/api/greet   # 400
    kill %1
    """#

    private static let english = #"""
    # Writing a plugin for Foo

    A plugin is a folder with a `plugin.json` and a program in any language. Foo runs the program in the
    background and talks to it over HTTP. The plugin can show a page in a window of Foo, offer interfaces for
    `foo plugin call`, or both.

    ## Steps

    1. Create a folder in the project of the user, not inside the folder of Foo. Write `plugin.json` and the program.
    2. Test the program without Foo, see “Test” below.
    3. `foo plugin install <folder>` checks `plugin.json` and links the folder to Foo.
    4. Ask the user to turn the plugin on in Foo › Settings › Plugins. There is no command for this, and there is
       no way around it. `foo settings plugins` opens the page, if you may use it.
    5. `foo plugin status` shows whether it runs. `foo plugin log <id>` shows its output.
    6. After a change, run `foo plugin restart <id>`. It fails if the program ends at once.
    7. `foo plugin call <id> <interface> '<json>'` calls an interface, and `foo plugin open <id>` opens the window.
       For both, the user has to allow this plugin for your token, or for calls without a token, in Foo › Settings ›
       Command Line.

    Steps 3, 5 and 6 need the right “Install and restart plugins”. `foo status` shows what you may do. Exit status 6
    means that the user has to allow it first. Ask for it instead of trying something else.

    ## plugin.json

    ```json
    \#(manifest)
    ```

    - `id` (required): lowercase letters, digits, dots and hyphens, up to 64 characters. Do not change it later: the
      data, the port and the rights belong to it.
    - `name` (required): shown to the user.
    - `command` (required): the program and its arguments. It runs in the folder of the plugin and without a shell.
      The program is looked up in the PATH of the user's shell, or in the folder if it begins with `./`. When this
      changes, the user has to turn the plugin on again.
    - `version`, `symbol`: `symbol` is a name from SF Symbols.
    - `page`: `path` is `/` by default, `width` and `height` are the first size of the window in points. Leave `page`
      out if there is none.
    - `interfaces`: `name` consists of lowercase letters, digits, dots, hyphens and underscores. `description` says
      what the interface does, and `arguments` what it takes. A caller sees only these in `foo plugin list`.
    - `arguments`: the members of the JSON object that the interface takes, `[]` if there are none. Do not repeat
      them in `description`.
      - `name` and `type` (required): `type` is `string`, `integer`, `number`, `boolean`, `array`, `object` or
        `any`. Use `any` when several types are allowed, and name them in `description`.
      - `required`: `false` by default.
      - `description`: also say here what an `array` or `object` contains.
      - `values`: a list of the only values that are allowed.
      - `default`: what the program uses when the argument is left out.
    - `permissions`: what the program may do with `foo`. Only `["ai"]` is possible, see “AI models”. The user agrees to
      it when turning the plugin on, and has to do so again when it changes. Leave it out if it is not needed.
    - Every `path` begins with a single `/`.

    ## The program

    Foo passes on only a few variables, such as HOME, PATH and LANG. It adds these:

    | Variable | Meaning |
    |---|---|
    | `PORT` | Listen on 127.0.0.1 and this port, within 30 seconds. Never choose another port. |
    | `FOO_PLUGIN_SECRET` | New at each start. |
    | `FOO_PLUGIN_DATA` | Folder for the files of the plugin. Do not write into the plugin's own folder. |

    - **Check the secret.** Any program and any website can send requests to a local port. Each request of Foo has the
      cookie `foo_secret=<secret>`. Refuse all others with 403, also those for the page. Never print the secret.
    - Listen only on 127.0.0.1, never on 0.0.0.0.
    - Stay in the foreground, and end within 5 seconds after SIGTERM. Foo ends the whole process group.
    - After a crash, Foo starts the program again up to 5 times.
    - Standard output and standard error go to the log. Do not write private data there.
    - The program does not have the permissions of Foo, such as Screen Recording. macOS asks for them separately.
    - Prefer TypeScript and Bun, and programs without dependencies. Foo installs nothing, and its own copy of Bun is not
      for plugins, so check first that the user has `bun`.

    ## Interfaces

    Foo sends a POST request with the JSON of the caller as its body, `{}` by default. It does not compare it with
    `arguments`, so the program has to check what it gets, and fill in the defaults.

    - 2xx: the body, as text, is the answer. Use JSON. At most 4 MB.
    - 4xx: the caller is wrong. The body is shown as the message, exit status 64.
    - Anything else: the plugin has failed. The body is shown as the message, exit status 1.
    - Redirects are not followed. To return a file, write it and return its path.
    - Foo has no time limit of its own. The caller can set one with `--timeout <seconds>`, and the request ends when
      the caller does. AI agents often stop a command after a few minutes, so for longer work start a job, return its
      id at once and offer a second interface for its state.

    ## AI models

    With `"permissions": ["ai"]`, the program can use the AI models that the user has set up in Foo. It needs no key
    and no library. Foo adds two variables:

    | Variable | Meaning |
    |---|---|
    | `FOO_CLI` | Path of `foo`. Do not rely on `foo` in the PATH. |
    | `FOO_TOKEN` | Read by `foo` itself. New at each start, and only for `foo ai`. Never print it. |

    - `$FOO_CLI ai ask -` reads a question from standard input and prints the answer while it is written.
    - `$FOO_CLI ai stream` takes a whole conversation with tools as JSON and prints one event per line.
      `foo ai stream -h` describes the format.
    - Pass private text over standard input, because every program can see the arguments of another one.
    - Leave the model out, so that the user can choose it. `$FOO_CLI ai models --json` lists the others.
    - Exit status 1 means that the request has failed, 5 that Settings › Command Line is turned off. The reason is on
      standard error, so show it. Kill `foo` to cancel a request.
    - Requests may cost money. Send them only when the user has asked for something.

    To test without Foo, set `FOO_CLI` to the path of `foo`. Your own token then has to allow “Use AI models”.

    ## Page

    - It is a normal web page. Fetch the interfaces with relative addresses, the cookie is sent automatically.
    - Use the font `system-ui` and support light and dark mode with `color-scheme: light dark`.
      The user can switch between them in the title bar. The page sees this as `prefers-color-scheme`, so it does not
      need a button of its own.
    - `<title>` becomes the title of the window. `localStorage` works.
    - The address of the page is `http://localhost:<port>`, and the cookie belongs to `localhost`. A request to
      `127.0.0.1` does not contain it.
    - WebSockets: connect to `ws://${location.host}/ws`. The program has to check the cookie in the `upgrade` request
      as well, because the check for other requests often does not run there.
    - **The page almost stops while its window is not visible**, for example when it is minimized.
      `requestAnimationFrame` stops, timers run about once a second, and messages of a WebSocket can wait for many
      seconds. Keep the state in the program, so that interfaces do not need the page. If one does need it, let it
      give up after a few seconds with a status 5xx that names `foo plugin open <id>`. Callers run this first.
    - Links to other sites open in the browser. Downloads, the camera and the microphone are not available.
    - The user can reload with ⌘R and open the web inspector with a right click.

    ## Test

    ```bash
    \#(test)
    ```

    ## Example

    `server.ts` for the `plugin.json` above, for [Bun](https://bun.sh) and without dependencies:

    ```ts
    \#(server)
    ```
    """#

    private static let chinese = #"""
    # 编写 Foo 插件

    插件是一个文件夹，包含 `plugin.json` 和一个用任何语言编写的程序。Foo 在后台运行这个程序，并通过 HTTP 与它通信。
    插件可以提供由 Foo 在窗口中打开的页面，也可以提供供 `foo plugin call` 调用的接口，或两者都有。

    ## 步骤

    1. 在用户的项目中新建文件夹，不要建在 Foo 的文件夹里。写好 `plugin.json` 和程序。
    2. 先不经过 Foo 测试程序，见下文“测试”。
    3. `foo plugin install <文件夹>` 检查 `plugin.json`，并把文件夹链接到 Foo。
    4. 请用户在 Foo ›“设置”›“插件”中启用。没有对应的命令，也不要设法绕过。有权限时，可以用 `foo settings plugins`
       打开这一页。
    5. `foo plugin status` 显示是否在运行，`foo plugin log <id>` 显示它的输出。
    6. 修改后运行 `foo plugin restart <id>`。程序一启动就退出时，这个命令会失败。
    7. `foo plugin call <id> <接口> '<json>'` 调用接口，`foo plugin open <id>` 打开窗口。两者都需要用户在
       Foo ›“设置”›“命令行”中，为你的 token 或不带 token 的调用开放这个插件。

    第 3、5、6 步需要“安装和重新启动插件”权限，`foo status` 显示你可以使用的命令。退出码 6 表示需要用户先授权，此时应
    告诉用户，不要改用别的办法。

    ## plugin.json

    ```json
    \#(manifest)
    ```

    - `id`（必填）：小写字母、数字、点和连字符，最多 64 个字符。以后不要更改，数据、端口和授权都与它对应。
    - `name`（必填）：显示给用户的名称。
    - `command`（必填）：程序及其参数，在插件的文件夹中运行，不经过 shell。程序按用户 shell 中的 PATH 查找，以 `./`
      开头时从插件的文件夹中查找。更改后，用户需要重新启用插件。
    - `version`、`symbol`：`symbol` 是 SF Symbols 的名称。
    - `page`：`path` 默认为 `/`，`width` 和 `height` 是窗口最初的大小，单位为点。没有页面时省略 `page`。
    - `interfaces`：`name` 由小写字母、数字、点、连字符和下划线组成。`description` 说明接口的作用，`arguments` 列出它的
      参数。调用方在 `foo plugin list` 中只能看到这些。
    - `arguments`：接口接受的 JSON 对象中的各个成员，不需要参数时写 `[]`。不要在 `description` 中重复。
      - `name`、`type`（必填）：`type` 为 `string`、`integer`、`number`、`boolean`、`array`、`object` 或 `any`。
        可以是多种类型时用 `any`，并在 `description` 中写明。
      - `required`：是否必填，默认为 `false`。
      - `description`：参数的说明。`array` 和 `object` 的内容也在这里写明。
      - `values`：列出所有允许的值。
      - `default`：省略这个参数时，程序使用的值。
    - `permissions`：程序可以通过 `foo` 使用的功能，目前只有 `["ai"]`，见“AI 模型”。用户在启用插件时同意，更改后需要
      重新启用。不需要时省略。
    - 所有 `path` 都以单个 `/` 开头。

    ## 程序

    Foo 只传入 HOME、PATH、LANG 等少量环境变量，并加上：

    | 环境变量 | 含义 |
    |---|---|
    | `PORT` | 在 30 秒内监听 127.0.0.1 的这个端口，不要改用其他端口 |
    | `FOO_PLUGIN_SECRET` | 密钥，每次启动都不同 |
    | `FOO_PLUGIN_DATA` | 保存插件数据的文件夹。不要把数据写入插件自己的文件夹 |

    - **检查密钥**：任何程序和网站都能向本机端口发送请求。Foo 的每个请求都带有 Cookie `foo_secret=<密钥>`，其他请求
      一律以 403 拒绝，包括对页面的请求。不要输出密钥。
    - 只监听 127.0.0.1，不要监听 0.0.0.0。
    - 在前台运行，收到 SIGTERM 后在 5 秒内退出。Foo 会结束整个进程组。
    - 意外退出后，Foo 最多重新启动 5 次。
    - 标准输出和标准错误写入日志，不要在其中写入隐私内容。
    - 程序不具有 Foo 的录屏等系统权限，需要时由 macOS 另行询问用户。
    - 优先使用 TypeScript 和 Bun，并尽量不使用依赖。Foo 不会安装任何东西，它自己下载的 Bun 也不供插件使用，因此请先确认
      用户已安装 `bun`。

    ## 接口

    Foo 发送 POST 请求，正文是调用方传入的 JSON，默认为 `{}`。Foo 不会按 `arguments` 检查它，程序需要自己检查参数，
    并填入默认值。

    - 2xx：正文（文本）就是回答，建议使用 JSON，最大 4 MB。
    - 4xx：调用方有误，正文作为错误信息显示，退出码为 64。
    - 其他：插件出错，正文作为错误信息显示，退出码为 1。
    - 不跟随重定向。要返回文件时，写入文件并返回路径。
    - Foo 本身不限时。调用方可以用 `--timeout <秒>` 限时，调用方退出时请求随之结束。AI 代理运行命令通常只等几分钟，
      更久的操作请作为任务启动，立即返回任务 id，再提供一个查询状态的接口。

    ## AI 模型

    写上 `"permissions": ["ai"]` 后，程序可以使用用户在 Foo 中设置的 AI 模型，不需要 API key，也不需要任何库。Foo 会
    加上两个环境变量：

    | 环境变量 | 含义 |
    |---|---|
    | `FOO_CLI` | `foo` 的路径。不要依赖 PATH 中的 `foo` |
    | `FOO_TOKEN` | 由 `foo` 自己读取，每次启动都不同，只能用于 `foo ai`。不要输出它 |

    - `$FOO_CLI ai ask -` 从标准输入读取问题，边生成边输出回答。
    - `$FOO_CLI ai stream` 读取 JSON 格式的完整对话（可以包含工具），每行输出一个事件，格式见 `foo ai stream -h`。
    - 隐私内容请通过标准输入传入，因为其他程序可以看到命令的参数。
    - 不要指定模型，由用户选择默认模型。`$FOO_CLI ai models --json` 列出其他模型。
    - 退出码 1 表示请求失败，5 表示“设置”›“命令行”已关闭。原因写在标准错误中，请显示给用户。结束 `foo` 进程即可取消
      请求。
    - 请求可能产生费用，只在用户需要时发送。

    不经过 Foo 测试时，把 `FOO_CLI` 设为 `foo` 的路径，此时你自己的 token 需要有“使用 AI 模型”权限。

    ## 页面

    - 就是普通的网页。用相对地址请求接口，Cookie 会自动带上。
    - 使用 `system-ui` 字体，并用 `color-scheme: light dark` 支持浅色和深色模式。用户可以在标题栏中切换，页面通过
      `prefers-color-scheme` 得知，不必自己提供切换按钮。
    - `<title>` 是窗口的标题。可以使用 `localStorage`。
    - 页面的地址是 `http://localhost:<端口>`，Cookie 只属于 `localhost`，发往 `127.0.0.1` 的请求不会带上它。
    - WebSocket：连接 `ws://${location.host}/ws`。程序在处理 `upgrade` 请求时也要检查 Cookie，对普通请求的检查通常
      管不到它。
    - **窗口不可见时（例如最小化），页面几乎停止运行**：`requestAnimationFrame` 停止，定时器约每秒一次，WebSocket
      消息可能延迟十几秒。请把状态保存在程序中，使接口不依赖页面。确实需要页面的接口，应在几秒后放弃，返回 5xx，
      并提示先运行 `foo plugin open <id>`。调用方也应先运行这个命令。
    - 指向其他网站的链接在浏览器中打开。不能下载文件，也不能使用摄像头和麦克风。
    - 用户可以按 ⌘R 重新载入，点按右键打开网页检查器。

    ## 测试

    ```bash
    \#(test)
    ```

    ## 示例

    与上面的 `plugin.json` 配套的 `server.ts`，使用 [Bun](https://bun.sh)，没有依赖：

    ```ts
    \#(server)
    ```
    """#
}

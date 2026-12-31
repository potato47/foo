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
      "service": {
        "command": ["bun", "server.ts"],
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
      },
      "views": [{ "id": "main", "title": "Hello", "path": "/", "width": 420, "height": 320 }]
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

    /// The names of the addresses come from the commands, which a test compares.
    static let api = #"""
    const { FOO_URL, FOO_TOKEN } = process.env;

    const problem = ({ message, ...rest }: Failure["error"]) => Object.assign(new Error(message), rest);

    async function request(path: string, body: unknown, signal?: AbortSignal) {
      const response = await fetch(FOO_URL + path, {
        method: "POST",
        headers: { Authorization: `Bearer ${FOO_TOKEN}` },
        body: JSON.stringify(body),
        signal,
      });
      if (response.ok) return response;
      const { error } = (await response.json()) as Failure;
      throw problem(error);
    }

    /** For example: `const { text } = await foo("/ui/input", { message: "Name" });` */
    async function foo<Path extends keyof API>(path: Path, body: API[Path][0], signal?: AbortSignal) {
      return (await (await request(path, body, signal)).json()) as API[Path][1];
    }

    /** The answer of a model while it is written. */
    async function* stream(body: AIRequest, signal?: AbortSignal) {
      const response = await request("/ai/stream", body, signal);
      let rest = "";
      for await (const part of response.body!.pipeThrough(new TextDecoderStream())) {
        const lines = (rest + part).split("\n");
        rest = lines.pop()!;
        for (const line of lines) {
          const event = JSON.parse(line) as AIEvent | Failure;
          if ("error" in event && "code" in event.error) throw problem(event.error);
          yield event as AIEvent;
        }
      }
    }

    interface Failure {
      error: {
        /** Status 400, 401 or 403, 403, 409, 500 and 503. */
        code: "invalidRequest" | "notAllowed" | "permissionDenied" | "cancelled" | "failed" | "unavailable";
        message: string;
        /** Only for AI models. Without it, the same request would most likely fail again. */
        reason?: "contextOverflow" | "temporary";
      };
    }

    /** The body and the answer of each address. */
    interface API {
      // "tool.screenshot"
      "/tool/screenshot/capture": [body: Target<"area" | "window" | "screen" | "scroll"> & CaptureOptions, answer: Image];
      /** Without `path`, the user selects an area. */
      "/tool/screenshot/ocr": [body: { path?: string }, answer: { text: string; codes: string[] }];
      /** The user picks a color. `value` has the format from the settings. */
      "/tool/screenshot/color": [body: {}, answer: { value: string; formats: Record<string, string> }];
      "/tool/screenshot/pin": [body: { path: string }, answer: {}];
      "/tool/screenshot/windows": [body: {}, answer: Window[]];
      "/tool/screenshot/displays": [body: {}, answer: Display[]];
      "/tool/screenshot/history": [body: { limit?: number }, answer: File[]];

      // "tool.recording"
      /** Answers when the recording runs, or with `duration`, when it is finished. */
      "/tool/recording/start": [body: Target<"area" | "window" | "screen"> & RecordingOptions, answer: Recording];
      "/tool/recording/pause": [body: {}, answer: Recording];
      "/tool/recording/resume": [body: {}, answer: Recording];
      "/tool/recording/stop": [body: {}, answer: Recording];
      "/tool/recording/discard": [body: {}, answer: Recording];
      "/tool/recording/status": [body: {}, answer: Recording];
      /** Converts or trims a video. The extension of `output` is mp4, mov or gif. */
      "/tool/recording/export": [
        body: { input: string; output: string; start?: number; end?: number; framesPerSecond?: number; width?: number },
        answer: { path: string; byteCount: number; duration: number },
      ];
      "/tool/recording/windows": [body: {}, answer: Window[]];
      "/tool/recording/displays": [body: {}, answer: Display[]];
      "/tool/recording/microphones": [body: {}, answer: { id: string; name: string; isDefault: boolean }[]];
      "/tool/recording/history": [body: { limit?: number }, answer: File[]];

      // "ui", which fails with "cancelled" when the user cancels
      /** Answers with the title of the button. Without `canCancel`, it is only a message. */
      "/ui/confirm": [
        body: Question & { buttons?: string[]; cancelButton?: string; canCancel?: boolean; isDestructive?: boolean },
        answer: { button: string },
      ];
      "/ui/input": [
        body: Question & { style?: "line" | "multiline" | "secure"; text?: string; placeholder?: string },
        answer: { text: string },
      ];
      "/ui/choose": [
        body: Question & { choices: string[]; selected?: string[]; allowsMultiple?: boolean },
        answer: { values: string[] },
      ];

      // "ai"
      "/ai/models": [body: {}, answer: { models: AIModel[]; defaultModel?: string }];
      "/ai/complete": [body: AIRequest, answer: AIMessage];
      /** Answers with one AIEvent per line, see `stream` above. */
      "/ai/stream": [body: AIRequest, answer: never];

      // "plugin"
      "/plugin/list": [body: {}, answer: PluginInfo[]];
      "/plugin/call": [
        body: { plugin: string; interface: string; arguments?: unknown; timeout?: number },
        answer: unknown,
      ];
      /** The same commands as in the search of Foo. */
      "/plugin/run": [body: { plugin: string; command: string }, answer: { output: string }];
      /** Without `view`, opens the first one. */
      "/plugin/open": [body: { plugin: string; view?: string }, answer: {}];
      /** Changes the icon of a view in the menu bar. What is left out becomes the default again. */
      "/plugin/menubar": [body: { plugin: string; view: string; title?: string; symbol?: string }, answer: {}];
      "/plugin/status": [body: {}, answer: PluginStatus[]];
      "/plugin/install": [body: { path: string }, answer: PluginStatus];
      "/plugin/restart": [body: { plugin: string }, answer: PluginStatus];
      "/plugin/log": [body: { plugin: string; lines?: number }, answer: { text: string }];

      // "app", except for the status, which needs no permission
      "/app/status": [body: {}, answer: { version: string; permissions: Record<string, boolean>; modules: string[] }];
      "/app/config/get": [body: { key?: string }, answer: Setting[]];
      /** Without `value`, restores the default. */
      "/app/config/set": [body: { key: string; value?: string }, answer: Setting];
      "/app/settings": [body: { page?: string }, answer: {}];
      "/app/panel": [body: {}, answer: {}];
    }

    /** In points, from the top left of the main display. */
    type Rect = { x: number; y: number; width: number; height: number };
    /** The user selects an area or a window if none is given. */
    type Target<Kind extends string> = { target: Kind; rect?: Rect; window?: number; display?: number };
    /** All paths are absolute. Without any of these, the image is saved to the folder from the settings. */
    type CaptureOptions = {
      output?: string;
      format?: "png" | "jpeg" | "heic";
      copies?: boolean;
      pins?: boolean;
      recognizesText?: boolean;
      annotates?: boolean;
      delay?: number;
      showsCursor?: boolean;
      includesShadow?: boolean;
    };
    type Image = { path?: string; width: number; height: number; text?: string };
    type RecordingOptions = {
      output?: string;
      duration?: number;
      framesPerSecond?: number;
      capturesMicrophone?: boolean;
      microphoneID?: string;
      capturesSystemAudio?: boolean;
      showsKeystrokes?: boolean;
      showsClicks?: boolean;
      showsCursor?: boolean;
    };
    type Recording = { path?: string; state: "idle" | "preparing" | "recording" | "paused" | "finishing"; duration: number };
    type Window = { id: number; app: string; title: string; frame: Rect };
    type Display = { id: number; name: string; frame: Rect; scale: number; isMain: boolean };
    type File = { path: string; date: string; width: number; height: number; duration?: number };
    /** `timeout` is in seconds. */
    type Question = { message: string; detail?: string; timeout?: number };
    type PluginInfo = {
      id: string;
      name: string;
      interfaces: { name: string; description?: string; arguments?: unknown[] }[];
      views: { id: string; title: string; placement: "window" | "menubar" }[];
      commands: { id: string; title: string; description?: string }[];
    };
    type PluginStatus = { id: string; state: string; problem?: string; folder: string };
    type Setting = { key: string; value: string; defaultValue: string; allowed?: string[] };

    /** The format of messages, tools and events is that of pi-ai: https://docs.earendil.com/pi/latest/ai */
    type AIRequest = {
      model?: string;
      context: { systemPrompt?: string; messages: object[]; tools?: object[] };
      options?: {
        /** "off" if left out. A level that the model does not have becomes the nearest one that it has. */
        reasoning?: Reasoning;
        /** The longest answer, including the thoughts. */
        maxTokens?: number;
        temperature?: number;
        /** The same for all requests of a conversation, which helps some providers to find it in their cache. */
        sessionId?: string;
        toolChoice?: "auto" | "none";
        cacheRetention?: "none" | "short" | "long";
      };
      timeout?: number;
    };
    type Reasoning = "off" | "minimal" | "low" | "medium" | "high" | "xhigh" | "max";
    /** What is missing is not known, for example for a server of the user. */
    type AIModel = {
      /** For `model` of a request. */
      id: string;
      name: string;
      provider: string;
      /** In tokens. */
      contextWindow?: number;
      /** In tokens. */
      maxTokens?: number;
      readsImages: boolean;
      /** Without "off", the model always thinks. With nothing else, it never does. */
      reasoning: Reasoning[];
      /** In US dollars for a million tokens. A tier replaces the prices of a request with a longer input. */
      cost?: Prices & { tiers?: (Prices & { inputTokensAbove: number })[] };
      /** How long the provider keeps the cache, in seconds. */
      cacheLifetime?: { short?: number; long?: number };
    };
    type Prices = { input: number; output: number; cacheRead: number; cacheWrite: number };
    type AIMessage = {
      role: "assistant";
      content: AIPart[];
      provider: string;
      model: string;
      /** "error" and "aborted" only in the event "error". */
      stopReason: "stop" | "length" | "toolUse" | "error" | "aborted";
      usage: AIUsage;
      /** When the request has started, in milliseconds since 1970. */
      timestamp: number;
      durationMs?: number;
      /** Of the provider. */
      responseId?: string;
    };
    /** In tokens. */
    type AIUsage = {
      /** Without cacheRead and cacheWrite. */
      input: number;
      /** Including the thoughts. */
      output: number;
      cacheRead: number;
      cacheWrite: number;
      /** The thoughts, if the provider tells. */
      reasoning?: number;
      /** All of the above, so this is how full the context window is. */
      totalTokens: number;
      /** In US dollars, an estimate from the prices unless `totalFromProvider` is true. */
      cost: Prices & { total: number; totalFromProvider?: boolean };
    };
    type AIPart =
      | { type: "text"; text: string }
      | { type: "thinking"; thinking: string }
      | { type: "toolCall"; id: string; name: string; arguments: Record<string, unknown> };
    type AIEvent =
      | { type: "text_delta" | "thinking_delta" | "toolcall_delta"; contentIndex: number; delta: string }
      | { type: "done"; reason: AIMessage["stopReason"]; message: AIMessage }
      /** What there is of the answer. A Failure follows as the last line. */
      | { type: "error"; reason: "error" | "aborted"; error: AIMessage }
      | { type: "start" | "text_start" | "text_end" | "thinking_start" | "thinking_end" | "toolcall_start" | "toolcall_end" };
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
       no way around it. `foo app settings plugins` opens the page.
    5. `foo plugin status` shows whether it runs. `foo plugin log <id>` shows its output.
    6. After a change, run `foo plugin restart <id>`. It fails if the program ends at once.
    7. `foo plugin call <id> <interface> '<json>'` calls an interface, and `foo plugin open <id>` opens the window.

    Exit status 6 means that a part of `foo` is not open to the command line. Ask the user to turn it on in
    Foo › Settings › Command Line instead of trying something else. `foo app status` shows what is open.

    ## plugin.json

    ```json
    \#(manifest)
    ```

    - `id` (required): lowercase letters, digits, dots and hyphens, up to 64 characters. Do not change it later: the
      data, the port and the permissions belong to it.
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
    - `permissions`: what the program may use of Foo, see “Using Foo”. The user agrees to it when turning the plugin on,
      and has to do so again when it changes. Ask only for what you need, and leave it out if that is nothing.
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
    - The program itself does not have the permissions of Foo, such as Screen Recording. Use the interface of Foo instead.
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

    ## Using Foo

    The program can take screenshots, ask the user, use AI models and more over HTTP. Name what it needs in
    `permissions`:

    | Permission | Allows |
    |---|---|
    | `tool.screenshot` | Take screenshots, read text on the screen or in images, pick colors |
    | `tool.recording` | Record the screen and sound, convert videos |
    | `ui` | Show messages and ask questions in a panel above all windows |
    | `ai` | Use the AI models that the user has set up, without a key |
    | `plugin` | Call and manage other plugins |
    | `app` | Read and change the settings of Foo |

    Foo then adds two variables. They do not depend on what is open to the command line.

    | Variable | Meaning |
    |---|---|
    | `FOO_URL` | The start of each address, such as `http://127.0.0.1:50000/v1`. |
    | `FOO_TOKEN` | Send it as `Authorization: Bearer <token>`. New at each start. Never print it. |

    - Every address needs POST with a JSON object. An empty body is the same as `{}`.
    - Only the program can call Foo, not the page. Offer an interface of your own for the page.
    - Closing the connection cancels a question, a selection or the answer of a model.
    - Leave the model out, so that the user can choose it. Requests may cost money, so send them only when the user has
      asked for something. Show the message of an error.
    - An agent sends the whole conversation each time. Add the messages of the model as they are: they contain signatures
      that some providers need, and an unchanged beginning comes from the cache. The rate of the cache is
      `cacheRead / (input + cacheRead + cacheWrite)`.
    - Shorten the conversation before `usage.totalTokens` gets close to `contextWindow` of the model, and when a request
      fails with the reason `contextOverflow`. After `temporary`, wait a little and try again, but not without end.
    - To test without Foo, answer these requests with a small server of your own, and set both variables.

    You can copy this, and leave out what you do not need:

    ```ts
    \#(api)
    ```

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
    4. 请用户在 Foo ›“设置”›“插件”中启用。没有对应的命令，也不要设法绕过。可以用 `foo app settings plugins`
       打开这一页。
    5. `foo plugin status` 显示是否在运行，`foo plugin log <id>` 显示它的输出。
    6. 修改后运行 `foo plugin restart <id>`。程序一启动就退出时，这个命令会失败。
    7. `foo plugin call <id> <接口> '<json>'` 调用接口，`foo plugin open <id>` 打开窗口。

    退出码 6 表示 `foo` 的这一部分没有对命令行开放。此时请用户在 Foo ›“设置”›“命令行”中打开，不要改用别的办法。
    `foo app status` 显示已开放的部分。

    ## plugin.json

    ```json
    \#(manifest)
    ```

    - `id`（必填）：小写字母、数字、点和连字符，最多 64 个字符。以后不要更改，数据、端口和权限都与它对应。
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
    - `permissions`：程序可以使用的 Foo 功能，见“使用 Foo 的功能”。用户在启用插件时同意，更改后需要重新启用。只申请需要的
      权限，不需要时省略。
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
    - 程序本身不具有 Foo 的录屏等系统权限，请改用 Foo 的接口。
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

    ## 使用 Foo 的功能

    程序可以通过 HTTP 截图、向用户提问、使用 AI 模型等。在 `permissions` 中写明需要的权限：

    | 权限 | 允许 |
    |---|---|
    | `tool.screenshot` | 截图、识别屏幕或图片中的文字、取色 |
    | `tool.recording` | 录制屏幕和声音、转换视频 |
    | `ui` | 在所有窗口上方显示提醒和提问 |
    | `ai` | 使用用户设置的 AI 模型，不需要 API key |
    | `plugin` | 调用和管理其他插件 |
    | `app` | 读取和修改 Foo 的设置 |

    Foo 会加上两个环境变量。它们与“设置”›“命令行”中的开关无关。

    | 环境变量 | 含义 |
    |---|---|
    | `FOO_URL` | 所有地址的开头，例如 `http://127.0.0.1:50000/v1` |
    | `FOO_TOKEN` | 以 `Authorization: Bearer <token>` 发送，每次启动都不同。不要输出它 |

    - 所有地址都使用 POST，正文是 JSON 对象。正文为空等同于 `{}`。
    - 只有程序可以调用 Foo，页面不行。页面需要时，由程序提供自己的接口。
    - 断开连接即可取消提问、框选或模型的回答。
    - 不要指定模型，由用户选择默认模型。请求可能产生费用，只在用户需要时发送。出错时显示其中的错误信息。
    - agent 每次都要发送完整的对话。模型的消息要原样加入：其中有些服务商需要的签名，而且开头不变才能使用缓存。缓存命中率为
      `cacheRead / (input + cacheRead + cacheWrite)`。
    - 在 `usage.totalTokens` 接近模型的 `contextWindow` 之前，或请求以 `contextOverflow` 失败时，缩短对话。遇到 `temporary`
      时稍后重试，但要限制次数。
    - 不经过 Foo 测试时，自己写一个小服务器回答这些请求，并设置这两个环境变量。

    下面的代码可以直接复制，不需要的部分可以删去：

    ```ts
    \#(api)
    ```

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

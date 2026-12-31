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

    /// Without a program.
    static let staticManifest = #"""
    {
      "id": "notes",
      "name": "Notes",
      "symbol": "note.text",
      "permissions": ["ui"],
      "views": [{ "id": "main", "menubar": "panel", "file": "ui/index.html", "width": 320, "height": 240 }],
      "commands": [
        { "id": "today", "title": "Copy the date", "run": "date +%F", "output": "copy" }
      ]
    }
    """#

    static let staticPage = #"""
    <!doctype html><meta charset="utf-8"><title>Notes</title>
    <style>:root { color-scheme: light dark; font: 14px system-ui }</style>
    <button id="add">Add</button> <ul id="list"></ul>
    <script type="module">
      const { url, token } = window.foo;

      async function call(path, body) {
        const response = await fetch(url + path, {
          method: "POST",
          headers: { Authorization: `Bearer ${token}` },
          body: JSON.stringify(body),
        });
        const answer = await response.json();
        if (!response.ok) throw Object.assign(new Error(answer.error.message), answer.error);
        return answer;
      }

      const notes = JSON.parse(localStorage.notes ?? "[]");
      function show() {
        list.replaceChildren(...notes.map((note) => Object.assign(document.createElement("li"), { textContent: note })));
        call("/plugin/menubar", { plugin: "notes", view: "main", title: String(notes.length || "") });
      }
      add.onclick = async () => {
        const answer = await call("/ui/input", { message: "New note" }).catch(() => null); // The user may cancel.
        if (!answer?.text) return;
        notes.push(answer.text);
        localStorage.notes = JSON.stringify(notes);
        show();
      };
      show();
    </script>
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
      views: { id: string; title: string; menubar?: "panel" | "window" }[];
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

    A plugin is a folder with a `plugin.json`. It fills in what it needs, and leaves out the rest:

    - `service`: a program in any language that runs in the background and talks to Foo over HTTP. Its interfaces are
      for scripts and AI agents, with `foo plugin call`.
    - `views`: pages that Foo shows in a window or below an icon in the menu bar. They come from the service, or are
      only files in the folder of the plugin.
    - `commands`: what the user starts from the search of Foo or with a shortcut. A command is a line for the shell,
      or an interface of the service.

    Take the smallest that does the job. A page that keeps its data in `localStorage` or a line for the shell needs no
    service. A service is for work that goes on without a page, and for interfaces.

    ## Steps

    1. Create a folder in the project of the user, not inside the folder of Foo. Write `plugin.json` and the rest.
    2. Test a service without Foo, see “Test” below.
    3. `foo plugin install <folder>` checks `plugin.json` and links the folder to Foo.
    4. Ask the user to turn the plugin on in Foo › Settings › Plugins. There is no command for this, and there is
       no way around it. `foo app settings plugins` opens the page.
    5. `foo plugin status` shows whether it runs, or `on` for a plugin without a service. `foo plugin log <id>` shows
       the output of its programs.
    6. After a change, run `foo plugin restart <id>`. It also loads pages from files again, and fails if the service
       ends at once.
    7. `foo plugin call <id> <interface> '<json>'` calls an interface, `foo plugin run <id> <command>` runs a command
       and prints its answer, and `foo plugin open <id> [view]` opens a view.

    Exit status 6 means that a part of `foo` is not open to the command line. Ask the user to turn it on in
    Foo › Settings › Command Line instead of trying something else. `foo app status` shows what is open.

    ## plugin.json

    ```json
    \#(manifest)
    ```

    - `id` (required): lowercase letters, digits, dots and hyphens, up to 64 characters. Do not change it later: the
      data, the port and the permissions belong to it.
    - `name` (required): shown to the user.
    - `version`, `symbol`: `symbol` is a name from SF Symbols.
    - `permissions`: what the plugin may use of Foo, see “Using Foo”. Ask only for what you need, and leave it out if
      that is nothing.
    - At least one of `service`, `views` and `commands`. Other members are mistakes.
    - The user agrees to `service.command`, to `run` of each command, to the permissions and to the folder. When one of
      them changes, the user has to turn the plugin on again.

    ### service

    - `command` (required): the program and its arguments. It runs in the folder of the plugin and without a shell.
      The program is looked up in the PATH of the user's shell, or in the folder if it begins with `./`.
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

    ### views

    - `id` (required), `title`, `symbol`: the last two are those of the plugin by default.
    - `path` or `file` (one of them is required): `path` is an address of the service, such as `/`. `file` is a file in
      the folder of the plugin, such as `ui/index.html`, and needs no service.
    - `menubar`: gives the view an icon of its own. Without it, the view opens in a window, and its page ends when the
      user closes the window. With it, the page loads when the plugin is turned on or Foo starts, and stays; closing
      only hides it. The value is what a click on the icon shows:
      - `panel`: hangs below the icon, always has the same size, and hides with a click somewhere else. For a quick look.
      - `window`: can be moved and resized, and stays open. For something to use beside other apps.
      The user can change this in the menu of the icon, so the page has to work in both.
    - `width` and `height`: the size of the page in points, without the title bar. The user can resize windows.

    ### commands

    - `id`, `title` (required), `description`, `symbol`.
    - `run` or `interface` (one of them is required): `run` is a line for `/bin/sh` with up to 500 characters. Put more
      into a file and run it. `interface` is the name of an interface of the service, which gets `{}`.
    - `output`: what happens with the answer when the user has started the command. `none` by default, `toast` shows it
      for a moment, and `copy` copies it. An error always appears.
    - A command takes no arguments. To ask the user for something, use `/ui/input` and the like, see “Using Foo”.

    Every `path` begins with a single `/`.

    ## The service

    Foo passes on only a few variables, such as HOME, PATH and LANG. It adds these:

    | Variable | Meaning |
    |---|---|
    | `PORT` | Listen on 127.0.0.1 and this port, within 30 seconds. Never choose another port. |
    | `FOO_PLUGIN_SECRET` | New at each start. |
    | `FOO_PLUGIN_DATA` | Folder for the files of the plugin. Do not write into the plugin's own folder. |
    | `FOO_URL`, `FOO_TOKEN` | Only with `permissions` or `views`, see “Using Foo”. |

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

    ## Commands

    `run` runs in the folder of the plugin with the variables above, except for `PORT` and `FOO_PLUGIN_SECRET`. The access
    to Foo ends with the command.

    - Standard output is the answer, at most 4 MB. Standard error goes to the log.
    - Any exit status but 0 is an error, which the user sees.
    - A command runs only once at a time. It has no time limit, and ends when the plugin is turned off.

    ## Using Foo

    Services, commands and pages from files can take screenshots, ask the user, use AI models and more over HTTP. Name what
    they need in `permissions`:

    | Permission | Allows |
    |---|---|
    | `tool.screenshot` | Take screenshots, read text on the screen or in images, pick colors |
    | `tool.recording` | Record the screen and sound, convert videos |
    | `ui` | Show messages and ask questions in a panel above all windows |
    | `ai` | Use the AI models that the user has set up, without a key |
    | `plugin` | Call and manage other plugins |
    | `app` | Read and change the settings of Foo |

    A plugin needs no permission to call its own interfaces, run its own commands, open its own views and change their icons.

    Programs find the access in two variables. It does not depend on what is open to the command line.

    | Variable | Meaning |
    |---|---|
    | `FOO_URL` | The start of each address, such as `http://127.0.0.1:50000/v1`. |
    | `FOO_TOKEN` | Send it as `Authorization: Bearer <token>`. New at each start. Never print it. |

    - Every address needs POST with a JSON object. An empty body is the same as `{}`.
    - A page from files finds the same in `window.foo.url` and `window.foo.token`. They work only in this page, and not in a
      frame. Begin with `const { url: FOO_URL, token: FOO_TOKEN } = window.foo` in a `<script type="module">`.
    - A page of the service cannot call Foo. Offer an interface of your own for it.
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

    ## Pages

    - Use the font `system-ui` and support light and dark mode with `color-scheme: light dark`.
      The user can switch between them in the title bar, or in the menu of the icon. The page sees this as
      `prefers-color-scheme`, so it does not need a button of its own.
    - `<title>` becomes the title of the window. `localStorage` works, and belongs to all views of the plugin with the same
      address.
    - Links to other sites open in the browser. Downloads, the camera and the microphone are not available.
    - The user can reload with ⌘R or in the menu of the icon, and open the web inspector with a right click.

    From the service:

    - It is a normal web page. Fetch the interfaces with relative addresses, the cookie is sent automatically.
    - The address of the page is `http://localhost:<port>`, and the cookie belongs to `localhost`. A request to
      `127.0.0.1` does not contain it.
    - WebSockets: connect to `ws://${location.host}/ws`. The program has to check the cookie in the `upgrade` request
      as well, because the check for other requests often does not run there.

    From files:

    - The address is `foo-plugin://<id>/`. The page reaches everything in the folder of `file` and below it, also as `/…`,
      and nothing outside of it. Put the page into a folder of its own, not beside secrets. What a tool like Vite builds
      works as it is.
    - To use the interfaces of your own service, call `/plugin/call` of Foo.

    **While nobody sees the page**, it is slow or stops: `requestAnimationFrame` stops, and messages of a WebSocket can
    wait for many seconds.

    - In a window that is covered or minimized, timers can stop for up to a minute.
    - In the menu bar, timers run about once a second. For something that changes each second, use an interval of 500 ms
      and calculate with `Date.now()`, never by counting.
    - Keep the state of a service in the program, so that interfaces do not need the page. If one does need it, let it
      give up after a few seconds with a status 5xx that names `foo plugin open <id>`. Callers run this first.

    ## Menu bar

    `/plugin/menubar`, or `foo plugin menubar <id> <view> --title 5 --symbol bell`, changes the icon of a view. What you leave
    out becomes the default again, and so does everything when the plugin restarts.

    - Send it only when the text has changed. It has one line with at most 40 characters, but keep it much shorter: when the
      menu bar is full, macOS hides icons. The view still opens from the search and the panel of Foo.
    - Escape closes the panel unless the page calls `preventDefault()`.

    ## Test

    ```bash
    \#(test)
    ```

    ## Example with a service

    `server.ts` for the `plugin.json` above, for [Bun](https://bun.sh) and without dependencies:

    ```ts
    \#(server)
    ```

    ## Example without a service

    `plugin.json`:

    ```json
    \#(staticManifest)
    ```

    `ui/index.html`:

    ```html
    \#(staticPage)
    ```
    """#

    private static let chinese = #"""
    # 编写 Foo 插件

    插件是一个包含 `plugin.json` 的文件夹。需要什么就写什么，其余都可以省略：

    - `service`：在后台运行的程序，可以用任何语言编写，通过 HTTP 与 Foo 通信。它的接口供脚本和 AI 代理用
      `foo plugin call` 调用。
    - `views`：视图，即由 Foo 显示的页面，可以放在窗口中，也可以放在状态栏图标下方。内容来自服务，或只是插件文件夹中的文件。
    - `commands`：指令，由用户在 Foo 的搜索中或用快捷键运行。一条指令是一行 shell 命令，或服务的一个接口。

    选择够用的最简单的做法：数据存在 `localStorage` 中的页面，或一行 shell 命令，都不需要服务。需要在没有页面时继续工作，
    或需要提供接口时，再使用服务。

    ## 步骤

    1. 在用户的项目中新建文件夹，不要建在 Foo 的文件夹里。写好 `plugin.json` 和其他文件。
    2. 有服务时，先不经过 Foo 测试它，见下文“测试”。
    3. `foo plugin install <文件夹>` 检查 `plugin.json`，并把文件夹链接到 Foo。
    4. 请用户在 Foo ›“设置”›“插件”中启用。没有对应的命令，也不要设法绕过。可以用 `foo app settings plugins`
       打开这一页。
    5. `foo plugin status` 显示是否在运行，没有服务的插件显示 `on`。`foo plugin log <id>` 显示它的程序的输出。
    6. 修改后运行 `foo plugin restart <id>`，静态页面也会重新载入。服务一启动就退出时，这个命令会失败。
    7. `foo plugin call <id> <接口> '<json>'` 调用接口，`foo plugin run <id> <指令>` 运行指令并输出结果，
       `foo plugin open <id> [视图]` 打开视图。

    退出码 6 表示 `foo` 的这一部分没有对命令行开放。此时请用户在 Foo ›“设置”›“命令行”中打开，不要改用别的办法。
    `foo app status` 显示已开放的部分。

    ## plugin.json

    ```json
    \#(manifest)
    ```

    - `id`（必填）：小写字母、数字、点和连字符，最多 64 个字符。以后不要更改，数据、端口和权限都与它对应。
    - `name`（必填）：显示给用户的名称。
    - `version`、`symbol`：`symbol` 是 SF Symbols 的名称。
    - `permissions`：插件可以使用的 Foo 功能，见“使用 Foo 的功能”。只申请需要的权限，不需要时省略。
    - `service`、`views`、`commands` 至少要有一个。写其他字段会报错。
    - 用户同意的是 `service.command`、每条指令的 `run`、权限和文件夹。其中之一更改后，用户需要重新启用插件。

    ### service

    - `command`（必填）：程序及其参数，在插件的文件夹中运行，不经过 shell。程序按用户 shell 中的 PATH 查找，以 `./`
      开头时从插件的文件夹中查找。
    - `interfaces`：`name` 由小写字母、数字、点、连字符和下划线组成。`description` 说明接口的作用，`arguments` 列出它的
      参数。调用方在 `foo plugin list` 中只能看到这些。
    - `arguments`：接口接受的 JSON 对象中的各个成员，不需要参数时写 `[]`。不要在 `description` 中重复。
      - `name`、`type`（必填）：`type` 为 `string`、`integer`、`number`、`boolean`、`array`、`object` 或 `any`。
        可以是多种类型时用 `any`，并在 `description` 中写明。
      - `required`：是否必填，默认为 `false`。
      - `description`：参数的说明。`array` 和 `object` 的内容也在这里写明。
      - `values`：列出所有允许的值。
      - `default`：省略这个参数时，程序使用的值。

    ### views

    - `id`（必填）、`title`、`symbol`：后两项默认与插件相同。
    - `path` 或 `file`（二选一，必填）：`path` 是服务中的地址，例如 `/`。`file` 是插件文件夹中的文件，例如
      `ui/index.html`，不需要服务。
    - `menubar`：让视图有自己的状态栏图标。省略时，视图在窗口中打开，关闭后页面随之结束。填写后，启用插件或 Foo 启动
      时就载入页面，并一直保留，关闭只是隐藏。它的值决定点按图标后显示什么：
      - `panel`：固定在图标下方，大小不变，点按别处就隐藏。适合看一眼的内容。
      - `window`：可以移动和调整大小，不会自动隐藏。适合放在其他应用旁边使用。
      用户可以在图标的右键菜单中更改，所以页面在两种形态下都要能用。
    - `width`、`height`：页面的大小，不含标题栏，单位为点。窗口的大小可以由用户调整。

    ### commands

    - `id`、`title`（必填）、`description`、`symbol`。
    - `run` 或 `interface`（二选一，必填）：`run` 是交给 `/bin/sh` 的一行命令，最多 500 个字符，更长时请写成文件再运行。
      `interface` 是服务中接口的名称，收到的参数为 `{}`。
    - `output`：用户运行指令后怎样处理结果。默认为 `none`；`toast` 短暂显示；`copy` 拷贝到剪贴板。出错时总会提示。
    - 指令没有参数。需要用户输入时，使用 `/ui/input` 等接口，见“使用 Foo 的功能”。

    所有 `path` 都以单个 `/` 开头。

    ## 服务

    Foo 只传入 HOME、PATH、LANG 等少量环境变量，并加上：

    | 环境变量 | 含义 |
    |---|---|
    | `PORT` | 在 30 秒内监听 127.0.0.1 的这个端口，不要改用其他端口 |
    | `FOO_PLUGIN_SECRET` | 密钥，每次启动都不同 |
    | `FOO_PLUGIN_DATA` | 保存插件数据的文件夹。不要把数据写入插件自己的文件夹 |
    | `FOO_URL`、`FOO_TOKEN` | 有 `permissions` 或 `views` 时提供，见“使用 Foo 的功能” |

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

    ## 指令

    `run` 在插件的文件夹中运行，环境变量与上面相同，但没有 `PORT` 和 `FOO_PLUGIN_SECRET`。指令结束后，它的 token 随之失效。

    - 标准输出就是结果，最大 4 MB。标准错误写入日志。
    - 退出码不是 0 即为出错，会提示用户。
    - 同一条指令同时只运行一次。没有时间限制，停用插件时结束。

    ## 使用 Foo 的功能

    服务、指令和静态页面可以通过 HTTP 截图、向用户提问、使用 AI 模型等。在 `permissions` 中写明需要的权限：

    | 权限 | 允许 |
    |---|---|
    | `tool.screenshot` | 截图、识别屏幕或图片中的文字、取色 |
    | `tool.recording` | 录制屏幕和声音、转换视频 |
    | `ui` | 在所有窗口上方显示提醒和提问 |
    | `ai` | 使用用户设置的 AI 模型，不需要 API key |
    | `plugin` | 调用和管理其他插件 |
    | `app` | 读取和修改 Foo 的设置 |

    插件调用自己的接口、运行自己的指令、打开自己的视图和更改它们的图标，都不需要权限。

    程序从两个环境变量得到地址和 token。它们与“设置”›“命令行”中的开关无关。

    | 环境变量 | 含义 |
    |---|---|
    | `FOO_URL` | 所有地址的开头，例如 `http://127.0.0.1:50000/v1` |
    | `FOO_TOKEN` | 以 `Authorization: Bearer <token>` 发送，每次启动都不同。不要输出它 |

    - 所有地址都使用 POST，正文是 JSON 对象。正文为空等同于 `{}`。
    - 静态页面从 `window.foo.url` 和 `window.foo.token` 得到同样的内容。它们只在这个页面中有效，嵌入的框架拿不到。
      在 `<script type="module">` 的开头写 `const { url: FOO_URL, token: FOO_TOKEN } = window.foo` 即可。
    - 由服务提供的页面不能调用 Foo。页面需要时，由服务提供自己的接口。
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

    - 使用 `system-ui` 字体，并用 `color-scheme: light dark` 支持浅色和深色模式。用户可以在标题栏或图标的菜单中切换，页面
      通过 `prefers-color-scheme` 得知，不必自己提供切换按钮。
    - `<title>` 是窗口的标题。可以使用 `localStorage`，同一插件中地址相同的视图共用它。
    - 指向其他网站的链接在浏览器中打开。不能下载文件，也不能使用摄像头和麦克风。
    - 用户可以按 ⌘R 或用图标的菜单重新载入，点按右键打开网页检查器。

    由服务提供的页面：

    - 就是普通的网页。用相对地址请求接口，Cookie 会自动带上。
    - 地址是 `http://localhost:<端口>`，Cookie 只属于 `localhost`，发往 `127.0.0.1` 的请求不会带上它。
    - WebSocket：连接 `ws://${location.host}/ws`。程序在处理 `upgrade` 请求时也要检查 Cookie，对普通请求的检查通常
      管不到它。

    静态页面：

    - 地址是 `foo-plugin://<id>/`。页面可以读取 `file` 所在文件夹中的全部内容，也可以用 `/…` 开头的地址，但不能读取文件夹以外的
      内容。请把页面放在单独的文件夹中，不要与密钥等放在一起。Vite 等工具生成的文件可以直接使用。
    - 要使用自己服务的接口，请调用 Foo 的 `/plugin/call`。

    **页面不可见时会变慢或停止**：`requestAnimationFrame` 停止，WebSocket 消息可能延迟十几秒。

    - 窗口被挡住或最小化时，定时器可能停止长达一分钟。
    - 在状态栏中，定时器约每秒一次。需要每秒更新时，用 500 毫秒的间隔，并用 `Date.now()` 计算，不要靠累计次数。
    - 有服务时，请把状态保存在程序中，使接口不依赖页面。确实需要页面的接口，应在几秒后放弃，返回 5xx，并提示先运行
      `foo plugin open <id>`。调用方也应先运行这个命令。

    ## 状态栏

    `/plugin/menubar` 或 `foo plugin menubar <id> <视图> --title 5 --symbol bell` 更改视图的图标和旁边的文字。省略的项恢复为
    默认值，重新启动插件后全部恢复。

    - 只在内容改变时发送。文字只能有一行，最多 40 个字符，但应尽量简短：状态栏放不下时，macOS 会隐藏图标。这时仍可从 Foo 的
      搜索和面板打开视图。
    - 按 Esc 关闭面板，除非页面调用了 `preventDefault()`。

    ## 测试

    ```bash
    \#(test)
    ```

    ## 有服务的示例

    与上面的 `plugin.json` 配套的 `server.ts`，使用 [Bun](https://bun.sh)，没有依赖：

    ```ts
    \#(server)
    ```

    ## 没有服务的示例

    `plugin.json`：

    ```json
    \#(staticManifest)
    ```

    `ui/index.html`：

    ```html
    \#(staticPage)
    ```
    """#
}

/** What Foo offers to the program and to the pages of a plugin. `foo plugin guide` explains it. */
declare module "foo" {
  export const foo: Foo;

  // ---------------------------------------------------------------- Program

  export interface Foo extends Commands {
    /** The only folder to keep data in. It survives updates of the plugin. */
    readonly dataFolder: string;

    // What the plugin answers. Registering the same name again replaces it.

    /** Something that the user starts from the search of Foo, with a shortcut or from its panel. */
    command(command: Command): Registration;
    /** Something that scripts and AI agents start with `foo plugin call`. The own pages can use it as well. */
    interface<const A extends Arguments = {}>(item: Interface<A>): Registration;
    /** Something that only the own pages can start, with `foo.invoke`. */
    handle(name: string, run: (args: any, call: Call) => unknown): Registration;

    // What the plugin shows.

    /** Creates a window and shows it. Changes and shows the one with the same `id` if there is one. */
    window(options: WindowOptions): Window;
    /** Creates an icon in the menu bar, or changes the one with the same `id`. */
    tray(options: TrayOptions): Tray;
    /** Reaches `foo.on` in all pages of the plugin that use `file`. */
    send(event: string, data?: unknown): void;

    // The life of the program.

    /** Tells Foo that everything is registered. Has to come within 30 seconds. */
    ready(): Promise<void>;
    /** Runs before Foo ends the program, and has 5 seconds. */
    onStop(body: () => Awaitable<void>): void;
    /** Starts `Bun.serve` on the port of the plugin. Only the pages of the plugin get through to `fetch`. */
    serve(options: ServeOptions): Promise<{ url: string; stop(): void }>;
    /** For servers without Bun, which have to check that the cookie `foo_secret` is the secret. */
    port(): Promise<{ port: number; secret: string }>;

    /** Throw it when the caller has made a mistake: `throw new foo.Invalid("…")`. */
    readonly Invalid: new (message: string) => Error;
  }

  export interface Command {
    id: string;
    title: string;
    /** A name from SF Symbols. */
    symbol?: string;
    /** For the callers of `foo plugin run`. */
    description?: string;
    /** In the panel of Foo from the start. The user can add and remove any command there. */
    inPanel?: boolean;
    /** Only `foo plugin run` prints a text. `copy` and `toast` are for the user. */
    run(
      call: Call,
    ): Awaitable<string | { copy: string } | { toast: string } | Window | void>;
  }

  export interface Interface<A extends Arguments> {
    name: string;
    description?: string;
    /** Foo checks them and fills in the defaults. */
    arguments?: A;
    /** Answers with JSON, or with a text. */
    run(args: Given<A>, call: Call): unknown;
  }

  export type WindowOptions = {
    /** Foo remembers the place, the size and the appearance for it. */
    id: string;
    title?: string;
    width?: number;
    height?: number;
    /** `true` by default. */
    resizable?: boolean;
    /** `true` by default. Without it, there is no title bar. */
    frame?: boolean;
    /** Hides with a click somewhere else and with Escape. The page goes on. */
    hideOnBlur?: boolean;
    /** `true` by default. Without it, Foo has no icon in the Dock and does not become the active app. */
    dock?: boolean;
    /** `true` by default. Without it, the page loads and runs, but nobody sees it yet. */
    show?: boolean;
    /** The user closes the window. `preventDefault` keeps it, for example to hide it instead. Call it before the first `await`. */
    onClose?(event: { preventDefault(): void }, window: Window): unknown;
  } & Content;

  /** A file in the folder of the plugin, or an address of its own server. */
  export type Content =
    { file: string; path?: undefined } | { path: string; file?: undefined };

  export interface Window {
    show(place?: { below: Tray }): void;
    /** Hides the window if it is in front, and shows it otherwise. */
    toggle(place?: { below: Tray }): void;
    /** The page goes on. */
    hide(): void;
    /** Ends the page, without `onClose`. */
    close(): void;
    set(change: {
      title?: string;
      width?: number;
      height?: number;
      resizable?: boolean;
    }): void;
  }

  export type TrayOptions = TrayLook & { id: string } & (
      | {
          /** What a click shows. The page loads at once and runs until the icon is removed. */
          view?: {
            width?: number;
            height?: number;
            /** A window that can be moved and resized, instead of a panel below the icon. */
            detached?: boolean;
          } & Content;
          onClick?: undefined;
        }
      | { view?: undefined; onClick(tray: Tray): unknown }
    );

  export interface TrayLook {
    /** A name from SF Symbols. */
    symbol?: string;
    /** A text beside the icon, up to 40 characters. */
    title?: string;
    /** For a right click, or for every click without `view` and `onClick`. A function runs each time it opens. */
    menu?: Menu | (() => Awaitable<Menu>);
  }

  export type Menu = MenuItem[];
  export type MenuItem =
    | "separator"
    | { header: string }
    | {
        label: string;
        detail?: string;
        symbol?: string;
        checked?: boolean;
        enabled?: boolean;
        click?(): unknown;
        submenu?: Menu;
      };

  export interface Tray extends Registration {
    /** Changes only what is given. */
    set(change: TrayLook): void;
    /** Shows and hides the view. */
    show(): void;
    hide(): void;
  }

  export interface Registration {
    remove(): void;
  }

  export interface Call {
    /** The caller has gone or does not want to wait any longer. */
    signal: AbortSignal;
  }

  export interface ServeOptions {
    fetch(
      request: Request,
      server: import("bun").Server<any>,
    ): Awaitable<Response | undefined | void>;
    websocket?: import("bun").WebSocketHandler<any>;
  }

  type Awaitable<T> = T | Promise<T>;

  type Kinds = {
    string: string;
    integer: number;
    number: number;
    boolean: boolean;
    array: unknown[];
    object: Record<string, unknown>;
    any: unknown;
  };
  export type Argument = {
    type: keyof Kinds;
    required?: boolean;
    description?: string;
    values?: readonly unknown[];
    default?: unknown;
  };
  export type Arguments = Record<string, Argument>;
  type Value<A extends Argument> = A["values"] extends readonly (infer V)[]
    ? V
    : Kinds[A["type"]];
  type Sure = { required: true } | { default: unknown };
  /** What `run` gets for the arguments of an interface. */
  export type Given<A extends Arguments> = {
    [K in keyof A as A[K] extends Sure ? K : never]: Value<A[K]>;
  } & {
    [K in keyof A as A[K] extends Sure ? never : K]?: Value<A[K]>;
  };

  // ---------------------------------------------------------------- Page

  /** `window.foo` in a page that uses `file`: `declare const foo: import("foo").Page;` */
  export interface Page extends Commands {
    /** Runs a function of `foo.handle`, or an interface of the plugin. */
    invoke<Answer = any>(
      name: string,
      args?: unknown,
      call?: Partial<Call>,
    ): Promise<Answer>;
    /** Gets what the program sends with `foo.send`. */
    on(event: string, listener: (data: any) => void): Registration;
  }

  // ---------------------------------------------------------------- Commands of Foo

  /**
   * The same as in the command line, for the modules in `permissions`. A failure has a `code`: "invalidRequest",
   * "notAllowed", "permissionDenied", "cancelled", "failed" or "unavailable". For AI models it may have a `reason`:
   * "contextOverflow" or "temporary". Without it, the same request would most likely fail again.
   */
  interface Commands {
    tool: {
      /** Permission "tool.screenshot". */
      screenshot: {
        capture: Method<
          Target<"area" | "window" | "screen" | "scroll"> & CaptureOptions,
          Screenshot
        >;
        /** Without `path`, the user selects an area. */
        ocr: Method<{ path?: string }, { text: string; codes: string[] }>;
        /** The user picks a color. `value` has the format from the settings. */
        color: Method<{}, { value: string; formats: Record<string, string> }>;
        pin: Method<{ path: string }, {}>;
        windows: Method<{}, WindowInfo[]>;
        displays: Method<{}, Display[]>;
        history: Method<{ limit?: number }, MediaFile[]>;
      };
      /** Permission "tool.recording". */
      recording: {
        /** Answers when the recording runs, or with `duration`, when it is finished. */
        start: Method<
          Target<"area" | "window" | "screen"> & RecordingOptions,
          Recording
        >;
        pause: Method<{}, Recording>;
        resume: Method<{}, Recording>;
        stop: Method<{}, Recording>;
        discard: Method<{}, Recording>;
        status: Method<{}, Recording>;
        /** Converts or trims a video. The extension of `output` is mp4, mov or gif. */
        export: Method<
          {
            input: string;
            output: string;
            start?: number;
            end?: number;
            framesPerSecond?: number;
            width?: number;
          },
          { path: string; byteCount: number; duration: number }
        >;
        windows: Method<{}, WindowInfo[]>;
        displays: Method<{}, Display[]>;
        microphones: Method<
          {},
          { id: string; name: string; isDefault: boolean }[]
        >;
        history: Method<{ limit?: number }, MediaFile[]>;
      };
      /** Permission "tool.preview". */
      preview: {
        /** Shows files or folders to the user. All of them share a window. */
        open: Method<{ paths: string[] }, {}>;
      };
      /** Permission "tool.speech". */
      speech: {
        /**
         * Reads a text aloud, after the ones that came before, and answers when it ends. With `waits: false`, it
         * answers at once. `voice` is an `id` from `voices`, `rate` is from 0.5 to 2, and `volume` from 0 to 1.
         */
        say: Method<
          {
            text: string;
            voice?: string;
            rate?: number;
            volume?: number;
            waits?: boolean;
          },
          {}
        >;
        /** Ends everything that is read or waits, also from others. Their calls fail with "cancelled". */
        stop: Method<{}, {}>;
        voices: Method<
          {},
          {
            id: string;
            name: string;
            language: string;
            quality: "standard" | "enhanced" | "premium";
          }[]
        >;
      };
    };
    /** Permission "ui". Fails with "cancelled" when the user cancels. */
    ui: {
      /** Answers with the title of the button. Without `canCancel`, it is only a message. */
      confirm: Method<
        Question & {
          buttons?: string[];
          cancelButton?: string;
          canCancel?: boolean;
          isDestructive?: boolean;
        },
        { button: string }
      >;
      input: Method<
        Question & {
          style?: "line" | "multiline" | "secure";
          text?: string;
          placeholder?: string;
        },
        { text: string }
      >;
      choose: Method<
        Question & {
          choices: string[];
          selected?: string[];
          allowsMultiple?: boolean;
        },
        { values: string[] }
      >;
    };
    /** Permission "ai". */
    ai: {
      models: Method<{}, { models: AIModel[]; defaultModel?: string }>;
      complete: Method<AIRequest, AIMessage>;
      /** The answer while it is written. Leaving the loop ends the request. */
      stream: (
        body: AIRequest,
        call?: Partial<Call>,
      ) => AsyncGenerator<AIEvent, void>;
    };
    /** Permission "plugin". */
    plugin: {
      /** All that are turned on, or only one of them. */
      list: Method<{ plugin?: string }, PluginInfo[]>;
      call: Method<
        {
          plugin: string;
          interface: string;
          arguments?: unknown;
          timeout?: number;
        },
        unknown
      >;
      /** The same commands as in the search of Foo. */
      run: Method<{ plugin: string; command: string }, { output: string }>;
      status: Method<{}, PluginStatus[]>;
      /** Looks in the sources of the user. */
      search: Method<{ text?: string }, PluginListing[]>;
      /** Also adds what it needs. The user has to turn all of them on. */
      install: Method<
        | { plugin: string; source?: string; version?: string }
        | { path: string }
        | { url: string },
        PluginStatus[]
      >;
      /** Updates what is off. The user has to update the others. */
      update: Method<
        { plugin?: string },
        { updated: PluginStatus[]; waiting: PluginStatus[] }
      >;
      /** Its data stays. */
      uninstall: Method<{ plugin: string }, {}>;
      restart: Method<{ plugin: string }, PluginStatus>;
      log: Method<{ plugin: string; lines?: number }, { text: string }>;
    };
    /** Permission "app", except for `status`, which needs none. */
    app: {
      status: Method<
        {},
        {
          version: string;
          permissions: Record<string, boolean>;
          modules: string[];
        }
      >;
      config: {
        get: Method<{ key?: string }, Setting[]>;
        /** Without `value`, restores the default. */
        set: Method<{ key: string; value?: string }, Setting>;
      };
      settings: Method<{ page?: string }, {}>;
      panel: Method<{}, {}>;
    };
  }

  type Method<Body, Answer> = {} extends Body
    ? (body?: Body, call?: Partial<Call>) => Promise<Answer>
    : (body: Body, call?: Partial<Call>) => Promise<Answer>;

  /** In points, from the top left of the main display. */
  export type Rect = { x: number; y: number; width: number; height: number };
  /** The user selects an area or a window if none is given. */
  export type Target<Kind extends string> = {
    target: Kind;
    rect?: Rect;
    window?: number;
    display?: number;
  };
  /** All paths are absolute. Without any of these, the image is saved to the folder from the settings. */
  export type CaptureOptions = {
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
  export type Screenshot = {
    path?: string;
    width: number;
    height: number;
    text?: string;
  };
  export type RecordingOptions = {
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
  export type Recording = {
    path?: string;
    state: "idle" | "preparing" | "recording" | "paused" | "finishing";
    duration: number;
  };
  export type WindowInfo = {
    id: number;
    app: string;
    title: string;
    frame: Rect;
  };
  export type Display = {
    id: number;
    name: string;
    frame: Rect;
    scale: number;
    isMain: boolean;
  };
  export type MediaFile = {
    path: string;
    date: string;
    width: number;
    height: number;
    duration?: number;
  };
  /** `timeout` is in seconds. */
  export type Question = { message: string; detail?: string; timeout?: number };
  export type PluginInfo = {
    id: string;
    name: string;
    version?: string;
    description?: string;
    interfaces: { name: string; description?: string; arguments?: unknown[] }[];
    commands: { id: string; title: string; description?: string }[];
  };
  export type PluginStatus = {
    id: string;
    version?: string;
    state: string;
    problem?: string;
    folder: string;
    /** Missing for a folder of the user. */
    source?: string;
    /** A later version. */
    update?: string;
  };
  export type PluginListing = {
    id: string;
    name: string;
    description?: string;
    /** The latest one that works with this Foo. */
    version?: string;
    installed?: string;
    problem?: string;
    source: string;
  };
  export type Setting = {
    key: string;
    value: string;
    defaultValue: string;
    allowed?: string[];
  };

  /** The format of messages, tools and events is that of pi-ai: https://docs.earendil.com/pi/latest/ai */
  export type AIRequest = {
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
  export type Reasoning =
    "off" | "minimal" | "low" | "medium" | "high" | "xhigh" | "max";
  /** What is missing is not known, for example for a server of the user. */
  export type AIModel = {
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
  export type Prices = {
    input: number;
    output: number;
    cacheRead: number;
    cacheWrite: number;
  };
  export type AIMessage = {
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
  export type AIUsage = {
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
  export type AIPart =
    | { type: "text"; text: string }
    | { type: "thinking"; thinking: string }
    | {
        type: "toolCall";
        id: string;
        name: string;
        arguments: Record<string, unknown>;
      };
  export type AIEvent =
    | {
        type: "text_delta" | "thinking_delta" | "toolcall_delta";
        contentIndex: number;
        delta: string;
      }
    | { type: "done"; reason: AIMessage["stopReason"]; message: AIMessage }
    /** What there is of the answer. The loop then throws. */
    | { type: "error"; reason: "error" | "aborted"; error: AIMessage }
    | {
        type:
          | "start"
          | "text_start"
          | "text_end"
          | "thinking_start"
          | "thinking_end"
          | "toolcall_start"
          | "toolcall_end";
      };
}

/** A failure that Foo reports to its caller. The codes are those of `RemoteError` in FooProtocol. */
export class Failure extends Error {
  constructor(
    readonly code: "invalidRequest" | "failed" | "cancelled",
    message: string,
    /** What the caller can do about it. */
    readonly reason?: "contextOverflow" | "temporary",
  ) {
    super(message);
  }
}

export interface Call {
  signal: AbortSignal;
  /** Sends something before the result. Foo passes the text on without looking at it. */
  emit(event: string): Promise<void>;
}

export type Methods = Record<string, (params: any, call: Call) => Promise<unknown>>;

type Pending = { resolve(value: unknown): void; reject(error: Error): void };

/**
 * Requests in both directions, one JSON object per line.
 *
 *   request    {"id": 1, "method": "models", "params": {…}}
 *   event      {"id": 1, "event": "…"}
 *   answer     {"id": 1, "result": …} or {"id": 1, "error": {"code": "failed", "message": "…"}}
 *   cancel     {"cancel": 1}
 *
 * Each side counts its own requests. Whether a line belongs to a request of this
 * side follows from its members: only a request has a method.
 */
export class Connection {
  private methods: Methods = {};
  private running = new Map<number, AbortController>();
  private pending = new Map<number, Pending>();
  private lastID = 0;

  constructor(private readonly write: (line: string) => Promise<void> | void) {}

  handle(methods: Methods) {
    this.methods = methods;
  }

  request<Result>(method: string, params: unknown = {}): Promise<Result> {
    const id = ++this.lastID;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve: resolve as Pending["resolve"], reject });
      void this.send({ id, method, params });
    });
  }

  /** Returns at the end of the input. */
  async read(input: ReadableStream<Uint8Array>) {
    const decoder = new TextDecoder();
    // A line with images is long, so its parts are joined only once.
    let parts: string[] = [];
    for await (const chunk of input as unknown as AsyncIterable<Uint8Array>) {
      const lines = decoder.decode(chunk, { stream: true }).split("\n");
      for (const line of lines.slice(0, -1)) {
        parts.push(line);
        this.receive(parts.join(""));
        parts = [];
      }
      parts.push(lines.at(-1)!);
    }
    for (const controller of this.running.values()) controller.abort();
  }

  private receive(line: string) {
    if (!line) return;
    const message = JSON.parse(line);
    if (message.cancel !== undefined) {
      this.running.get(message.cancel)?.abort();
    } else if (message.method !== undefined) {
      void this.run(message.id, message.method, message.params ?? {});
    } else if (message.event === undefined) {
      const pending = this.pending.get(message.id);
      this.pending.delete(message.id);
      if (message.error) pending?.reject(new Failure(message.error.code, message.error.message, message.error.reason));
      else pending?.resolve(message.result);
    }
  }

  private async run(id: number, name: string, params: unknown) {
    const controller = new AbortController();
    this.running.set(id, controller);
    try {
      const method = this.methods[name];
      if (!method) throw new Failure("invalidRequest", `Unknown method: ${name}`);
      const emit = (event: string) => this.send({ id, event });
      const result = await method(params, { signal: controller.signal, emit });
      await this.send({ id, result: result ?? null });
    } catch (error) {
      const code = controller.signal.aborted ? "cancelled" : error instanceof Failure ? error.code : "failed";
      const message = error instanceof Error ? error.message : String(error);
      const reason = code === "failed" && error instanceof Failure ? error.reason : undefined;
      await this.send({ id, error: { code, message, reason } });
    } finally {
      this.running.delete(id);
    }
  }

  private async send(message: unknown) {
    await this.write(JSON.stringify(message) + "\n");
  }
}

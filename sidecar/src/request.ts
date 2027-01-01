import type {
  Context,
  Message,
  SimpleStreamOptions,
  Usage,
} from "@earendil-works/pi-ai";
import { Failure } from "./connection";
import { text } from "./text";

/** What `foo ai stream` reads. */
export interface Request {
  model: { provider: string; id: string };
  context: Context;
  options: SimpleStreamOptions;
}

const isObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);
const invalid = (english: string, chinese: string) =>
  new Failure("invalidRequest", text(english, chinese));
/** Whether a value is valid, and what it should be. */
type Check = readonly [
  isValid: (value: unknown) => boolean,
  english: string,
  chinese: string,
];
const oneOf = (...values: string[]): Check => {
  const list = values.join(", ");
  return [(value) => values.includes(value as string), list, list];
};

/**
 * The only options that a caller may set.
 *
 * Never add one that changes where a request goes or what authenticates it, such
 * as `headers`, `env` or `apiKey`: any caller could then send the keys of the
 * user to a server of its own.
 */
const options: Record<string, Check> = {
  reasoning: oneOf("off", "minimal", "low", "medium", "high", "xhigh", "max"),
  maxTokens: [
    (value) => Number.isInteger(value) && (value as number) > 0,
    "a positive integer",
    "正整数",
  ],
  temperature: [
    (value) => typeof value === "number" && value >= 0,
    "a number that is not negative",
    "非负数",
  ],
  sessionId: [(value) => typeof value === "string", "a string", "字符串"],
  toolChoice: oneOf("auto", "none"),
  cacheRetention: oneOf("none", "short", "long"),
};

/** Reads a request, and explains what is wrong with it. */
export function parseRequest(json: string, defaultModel?: string): Request {
  let request: unknown;
  try {
    request = JSON.parse(json);
  } catch {
    throw invalid("The request is not valid JSON.", "请求不是有效的 JSON。");
  }
  // Foo itself takes care of “timeout”.
  checkObject(text("The request", "请求"), request, [
    "model",
    "context",
    "options",
    "timeout",
  ]);

  const name = request.model ?? defaultModel;
  if (name === undefined) {
    throw new Failure(
      "failed",
      text(
        "No model is named, and there is no default. Choose one in Foo › Settings › AI.",
        "没有指定模型，也没有默认模型。请在 Foo ›“设置”›“AI”中选择。",
      ),
    );
  }
  if (typeof name !== "string")
    throw invalid("“model” must be a string.", "“model”必须是字符串。");
  const model = parseModel(name);
  return {
    model,
    context: parseContext(request.context, model),
    options: parseOptions(request.options ?? {}),
  };
}

/** The identifiers of some models contain slashes as well. */
export function parseModel(name: string): Request["model"] {
  const index = name.indexOf("/");
  if (index < 1 || index === name.length - 1) {
    throw invalid(
      `“${name}” is not a model. Use <provider>/<model> from \`foo ai models\`.`,
      `“${name}”不是模型。请使用 \`foo ai models\` 中的 <服务商>/<模型>。`,
    );
  }
  return { provider: name.slice(0, index), id: name.slice(index + 1) };
}

function parseOptions(value: unknown): SimpleStreamOptions {
  checkObject("“options”", value, Object.keys(options));
  for (const [name, option] of Object.entries(value)) {
    const [isValid, english, chinese] = options[name]!;
    if (!isValid(option)) {
      throw invalid(
        `“options.${name}” must be ${english}.`,
        `“options.${name}”必须是${chinese}。`,
      );
    }
  }
  // The library knows no “off”. It is the same as nothing.
  const { reasoning, ...rest } = value;
  return (reasoning === "off" ? rest : value) as SimpleStreamOptions;
}

function parseContext(value: unknown, model: Request["model"]): Context {
  checkObject("“context”", value, ["systemPrompt", "messages", "tools"]);
  const { systemPrompt, messages, tools } = value;
  if (systemPrompt !== undefined && typeof systemPrompt !== "string") {
    throw invalid(
      "“context.systemPrompt” must be a string.",
      "“context.systemPrompt”必须是字符串。",
    );
  }
  if (!Array.isArray(messages) || messages.length === 0) {
    throw invalid(
      "“context.messages” must be a list with at least one message.",
      "“context.messages”必须是列表，并至少有一条消息。",
    );
  }
  if (tools !== undefined && !(Array.isArray(tools) && tools.every(isTool))) {
    throw invalid(
      "Each of “context.tools” needs “name”, “description” and “parameters”.",
      "“context.tools”中的每一项都需要“name”“description”和“parameters”。",
    );
  }
  return {
    ...(systemPrompt === undefined ? {} : { systemPrompt }),
    messages: messages.map((message, index) =>
      parseMessage(message, index, model),
    ),
    ...(tools === undefined ? {} : { tools: tools as Context["tools"] }),
  };
}

const isTool = (value: unknown) =>
  isObject(value) &&
  typeof value.name === "string" &&
  typeof value.description === "string" &&
  isObject(value.parameters);

/** Whether a part of a message is an image. */
export const containsImage = ({ messages }: Context) =>
  messages.some(
    ({ content }) =>
      typeof content !== "string" &&
      content.some((part) => part.type === "image"),
  );

const emptyUsage: Usage = {
  input: 0,
  output: 0,
  cacheRead: 0,
  cacheWrite: 0,
  totalTokens: 0,
  cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
};

/** Fills in what pi-ai records about a message, so that a caller can write one by hand. */
function parseMessage(
  value: unknown,
  index: number,
  model: Request["model"],
): Message {
  const place = `context.messages[${index}]`;
  const fail = (english: string, chinese: string) =>
    invalid(`“${place}${english}`, `“${place}${chinese}`);
  if (!isObject(value)) throw fail("” must be an object.", "”必须是对象。");
  const { role, content } = value;
  if (
    typeof content !== "string" &&
    !(Array.isArray(content) && content.every(isObject))
  ) {
    throw fail(
      ".content” must be a string or a list of parts.",
      ".content”必须是字符串或由各部分组成的列表。",
    );
  }
  const parts =
    typeof content === "string" ? [{ type: "text", text: content }] : content;
  const timestamp =
    typeof value.timestamp === "number" ? value.timestamp : Date.now();
  switch (role) {
    case "system":
    case "user":
      return { ...value, timestamp } as unknown as Message;
    case "assistant":
      return {
        api: "",
        provider: model.provider,
        model: model.id,
        stopReason: "stop",
        usage: emptyUsage,
        ...value,
        content: parts,
        timestamp,
      } as unknown as Message;
    case "toolResult":
      if (
        typeof value.toolCallId !== "string" ||
        typeof value.toolName !== "string"
      ) {
        throw fail(
          "” needs “toolCallId” and “toolName”.",
          "”需要“toolCallId”和“toolName”。",
        );
      }
      return {
        isError: false,
        ...value,
        content: parts,
        timestamp,
      } as unknown as Message;
    default:
      throw fail(
        ".role” must be system, user, assistant or toolResult.",
        ".role”必须是 system、user、assistant 或 toolResult。",
      );
  }
}

function checkObject(
  place: string,
  value: unknown,
  members: string[],
): asserts value is Record<string, unknown> {
  if (!isObject(value))
    throw invalid(`${place} must be an object.`, `${place}必须是对象。`);
  const unknown = Object.keys(value).find((name) => !members.includes(name));
  if (unknown !== undefined) {
    const allowed = members.join(", ");
    throw invalid(
      `${place} must not contain “${unknown}”. Allowed: ${allowed}.`,
      `${place}不能包含“${unknown}”，可用的有：${allowed}。`,
    );
  }
}

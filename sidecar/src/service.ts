import { openAICompletionsApi } from "@earendil-works/pi-ai/api/openai-completions.lazy";
import {
  createModels,
  createProvider,
  getSupportedThinkingLevels,
  type MutableModels,
  type Provider,
} from "@earendil-works/pi-ai/models";
import { builtinProviders } from "@earendil-works/pi-ai/providers/all";
import { isContextOverflow } from "@earendil-works/pi-ai/utils/overflow";
import { isRetryableAssistantError } from "@earendil-works/pi-ai/utils/retry";
import type {
  Api,
  AssistantMessage,
  AssistantMessageEvent,
  Model,
  ModelThinkingLevel,
  ThinkingLevelMap,
} from "@earendil-works/pi-ai";
import { type Connection, Failure, type Methods } from "./connection";
import { KeychainCredentials } from "./credentials";
import { containsImage, parseRequest } from "./request";
import { setLanguage, text } from "./text";

/** A server of the user with an API like that of OpenAI. */
interface Endpoint {
  id: string;
  name: string;
  baseURL: string;
  models: EndpointModel[];
}

/** The user may leave out everything that is optional. */
interface EndpointModel {
  id: string;
  name?: string;
  readsImages: boolean;
  /** The levels that it knows. Without them, it never thinks. */
  reasoning?: ModelThinkingLevel[];
  contextWindow?: number;
  maxTokens?: number;
  /** In US dollars for a million tokens. */
  price?: { input: number; output: number; cacheRead?: number };
}

/** They need files or addresses besides a key, or a list of models from the network. */
const unsupported = new Set([
  "amazon-bedrock",
  "azure",
  "github-copilot",
  "google-vertex",
  "radius",
]);

const supportedProviders = () =>
  builtinProviders().filter(
    (provider) =>
      !unsupported.has(provider.id) &&
      provider.auth.apiKey?.login &&
      provider.getModels().length > 0,
  );

export function createService(
  foo: Pick<Connection, "request">,
  builtin: Provider[] = supportedProviders(),
): Methods {
  const models = createModels({
    credentials: new KeychainCredentials(foo),
    // Only the accounts in the settings count, not what happens to be on this Mac.
    authContext: { env: async () => undefined, fileExists: async () => false },
  });
  for (const provider of builtin) models.setProvider(provider);
  let endpoints: Endpoint[] = [];
  /** Nothing for the models of a provider, about which the library knows everything. */
  const endpointModel = (model: Model<Api>) =>
    endpoints
      .find(({ id }) => id === model.provider)
      ?.models.find(({ id }) => id === model.id);
  let userAgent = "Foo";

  return {
    async configure(params: {
      version: string;
      isChinese: boolean;
      endpoints: Endpoint[];
    }) {
      userAgent = `Foo/${params.version}`;
      setLanguage(params.isChinese);
      models.clearProviders();
      // A server with the same identifier hides a provider. Foo then only hands out the key of the server.
      for (const provider of [
        ...builtin,
        ...params.endpoints.map(endpointProvider),
      ])
        models.setProvider(provider);
      endpoints = params.endpoints;
    },

    async providers() {
      return Promise.all(
        builtin.map(async (provider) => ({
          id: provider.id,
          name: provider.name,
          fields: await fields(provider),
        })),
      );
    },

    async login(
      { provider: id, values }: { provider: string; values: string[] },
      { signal },
    ) {
      const answers = [...values];
      await models.login(id, "api_key", {
        signal,
        prompt: async () => answers.shift() ?? "",
        notify() {},
      });
    },

    async logout({ provider }: { provider: string }) {
      await models.logout(provider);
    },

    async models() {
      return (await models.getAvailable()).map((model) => {
        const own = endpointModel(model);
        return {
          id: `${model.provider}/${model.id}`,
          name: model.name,
          provider: models.getProvider(model.provider)?.name ?? model.provider,
          contextWindow: (own ?? model).contextWindow,
          maxTokens: (own ?? model).maxTokens,
          readsImages: model.input.includes("image"),
          reasoning: getSupportedThinkingLevels(model),
          cost: own && !own.price ? undefined : model.cost,
          cacheLifetime: model.promptCache,
        };
      });
    },

    async stream(
      params: { request: string; defaultModel?: string },
      { signal, emit },
    ) {
      const {
        model: name,
        context,
        options,
      } = parseRequest(params.request, params.defaultModel);
      const model = await findModel(models, name.provider, name.id);
      // The library would leave them out without a word.
      if (containsImage(context) && !model.input.includes("image")) {
        throw new Failure(
          "invalidRequest",
          text(
            `“${name.id}” cannot read images.`,
            `“${name.id}”不能识别图片。`,
          ),
        );
      }
      const own = endpointModel(model);
      const stream = models.streamSimple(model, context, {
        ...options,
        signal,
        identity: { userAgent: { custom: userAgent } },
        // Some servers refuse a limit that is too high, so none is sent if the right one is unknown.
        ...(own && !own.maxTokens && options.maxTokens === undefined
          ? { onPayload: withoutLimit }
          : {}),
      });
      for await (const event of stream) {
        await emit(JSON.stringify(publicEvent(event)));
        if (event.type === "error") {
          throw new Failure(
            "failed",
            event.error.errorMessage ||
              text("The provider reported an error.", "服务商报告了错误。"),
            reason(event.error),
          );
        }
      }
    },
  };
}

async function findModel(
  models: MutableModels,
  provider: string,
  id: string,
): Promise<Model<Api>> {
  const model = models.getModel(provider, id);
  if (!model) {
    throw new Failure(
      "invalidRequest",
      text(
        `There is no model “${provider}/${id}”. See \`foo ai models\`.`,
        `没有模型“${provider}/${id}”，见 \`foo ai models\`。`,
      ),
    );
  }
  if (!(await models.checkAuth(provider))) {
    const name = models.getProvider(provider)?.name ?? provider;
    throw new Failure(
      "failed",
      text(
        `There is no account for ${name}. Add one in Foo › Settings › AI.`,
        `没有 ${name} 的账户，请在 Foo ›“设置”›“AI”中添加。`,
      ),
    );
  }
  return model;
}

/** Providers only send a text, and the library knows what they write. */
function reason(message: AssistantMessage): Failure["reason"] {
  // Some of these look like a limit of requests as well, but the same request would fail again.
  if (isContextOverflow(message)) return "contextOverflow";
  return isRetryableAssistantError(message) ? "temporary" : undefined;
}

/**
 * Leaves out `partial`, the whole message so far. It would make the output grow
 * with the square of its length.
 */
export function publicEvent(event: AssistantMessageEvent): object {
  if (!("partial" in event)) return event;
  const { partial, ...rest } = event;
  if (event.type !== "toolcall_start") return rest;
  const call = partial.content[event.contentIndex];
  return call?.type === "toolCall"
    ? { ...rest, id: call.id, name: call.name }
    : rest;
}

function withoutLimit(payload: unknown) {
  const {
    max_tokens: _,
    max_completion_tokens: __,
    ...rest
  } = payload as Record<string, unknown>;
  return rest;
}

/** Finds out what a provider asks for when somebody signs in. */
async function fields(provider: Provider) {
  const fields: { label: string; isSecret: boolean }[] = [];
  await provider.auth.apiKey?.login?.({
    signal: new AbortController().signal,
    notify() {},
    async prompt(prompt) {
      fields.push({
        label: prompt.message.replace(/^Enter /, ""),
        isSecret: prompt.type === "secret",
      });
      return "-";
    },
  });
  return fields;
}

/** The library leaves out a level that is null, and the highest two unless they have a name. */
function levelMap(levels: ModelThinkingLevel[]): ThinkingLevelMap {
  const map: ThinkingLevelMap = {};
  for (const level of [
    "off",
    "minimal",
    "low",
    "medium",
    "high",
    "xhigh",
    "max",
  ] as const) {
    if (!levels.includes(level)) map[level] = null;
    else if (level !== "off") map[level] = level;
  }
  return map;
}

function endpointProvider({ id, name, baseURL, models }: Endpoint): Provider {
  return createProvider({
    id,
    name,
    baseUrl: baseURL,
    auth: {
      apiKey: {
        name,
        // Servers on this Mac often need no key, but the library insists on one.
        resolve: async ({ credential }) => ({
          auth: { apiKey: credential?.key || "none" },
        }),
      },
    },
    models: models.map((model): Model<"openai-completions"> => ({
      id: model.id,
      name: model.name ?? model.id,
      api: "openai-completions",
      provider: id,
      baseUrl: baseURL,
      reasoning: model.reasoning !== undefined,
      thinkingLevelMap: model.reasoning && levelMap(model.reasoning),
      input: model.readsImages ? ["text", "image"] : ["text"],
      cost: {
        input: model.price?.input ?? 0,
        output: model.price?.output ?? 0,
        cacheRead: model.price?.cacheRead ?? model.price?.input ?? 0,
        // These servers do not charge more for it.
        cacheWrite: model.price?.input ?? 0,
      },
      contextWindow: model.contextWindow ?? 1_000_000,
      maxTokens: model.maxTokens ?? 32_000,
      compat: {
        supportsStore: false,
        supportsDeveloperRole: false,
        maxTokensField: "max_tokens",
      },
    })),
    api: openAICompletionsApi(),
  });
}

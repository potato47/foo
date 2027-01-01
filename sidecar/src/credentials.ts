import type {
  Credential,
  CredentialInfo,
  CredentialStore,
} from "@earendil-works/pi-ai";
import type { Connection } from "./connection";

/**
 * The credentials in the keychain, which only Foo can read.
 *
 * They are not kept here, so that a change in the settings counts at once.
 */
export class KeychainCredentials implements CredentialStore {
  private changes = new Map<string, Promise<unknown>>();

  constructor(private readonly foo: Pick<Connection, "request">) {}

  async read(provider: string) {
    return (
      (await this.foo.request<Credential | null>("credentials.read", {
        provider,
      })) ?? undefined
    );
  }

  list(): Promise<CredentialInfo[]> {
    return this.foo.request("credentials.list");
  }

  /** One after the other, because each change depends on the one before. */
  modify(
    provider: string,
    change: (
      current: Credential | undefined,
    ) => Promise<Credential | undefined>,
  ) {
    const previous = this.changes.get(provider) ?? Promise.resolve();
    const next = previous
      .catch(() => {})
      .then(async () => {
        const current = await this.read(provider);
        const credential = await change(current);
        if (!credential) return current;
        await this.foo.request("credentials.write", { provider, credential });
        return credential;
      });
    this.changes.set(provider, next);
    return next;
  }

  async delete(provider: string) {
    await (this.changes.get(provider) ?? Promise.resolve()).catch(() => {});
    await this.foo.request("credentials.write", { provider, credential: null });
  }
}

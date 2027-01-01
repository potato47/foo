import { createWriteStream } from "node:fs";
import { Socket } from "node:net";
import { Connection } from "./connection";

/**
 * The connection of a program that Foo has started. Foo writes to descriptor 3
 * and reads from 4, so that everything on standard output is only for the log.
 */
export function openChannel() {
  const output = createWriteStream("", { fd: 4, autoClose: false });
  // Foo has gone. The input ends as well, and with it the program.
  output.on("error", () => {});
  const connection = new Connection((line) => {
    if (output.write(line)) return;
    return new Promise<void>((resolve) => output.once("drain", resolve));
  });
  // Reading a file would keep Node from ending, because it waits for the read.
  const input =
    "Bun" in globalThis
      ? Bun.file(3).stream()
      : new Socket({ fd: 3, readable: true, writable: false });
  return { connection, input: input as unknown as AsyncIterable<Uint8Array> };
}

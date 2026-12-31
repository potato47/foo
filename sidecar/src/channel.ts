import { createWriteStream } from "node:fs";
import { Connection } from "./connection";

/**
 * The connection of a program that Foo has started. Foo reads from descriptor 4
 * and writes to 3, so that everything on standard output is only for the log.
 */
export function openChannel() {
  const output = createWriteStream("", { fd: 4, autoClose: false });
  const connection = new Connection((line) => {
    if (output.write(line)) return;
    return new Promise<void>((resolve) => output.once("drain", resolve));
  });
  // Foo has gone. The input ends as well, and with it the program.
  output.on("error", () => {});
  return { connection, input: Bun.file(3).stream() };
}

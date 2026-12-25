import { Connection } from "./connection";
import { createService } from "./service";

// Standard output belongs to Foo, and dependencies may print something.
console.log = console.info = console.debug = console.warn = console.error;

const connection = new Connection((line) => {
  if (process.stdout.write(line)) return;
  return new Promise<void>((resolve) => process.stdout.once("drain", resolve));
});
connection.handle(createService(connection));

await connection.read(Bun.stdin.stream());
// Foo has quit, or it has crashed.
process.exit(0);

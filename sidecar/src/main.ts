import { openChannel } from "./channel";
import { createService } from "./service";

const { connection, input } = openChannel();
connection.handle(createService(connection));

await connection.read(input);
// Foo has quit, or it has crashed.
process.exit(0);

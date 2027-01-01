import { version } from "../Packages/FooKit/Sources/Bun/Resources/bun.json";

if (Bun.version !== version) {
  console.error(`Foo uses Bun ${version}, but this is ${Bun.version}.`);
  process.exit(1);
}

import { cp } from "node:fs/promises";
import { join } from "node:path";

// `--outdir` is the folder that becomes `Foo.app/Contents/Resources/sdk`. The
// module is in a folder with its name, because the runtime looks for it there.
const outdir = process.argv[process.argv.indexOf("--outdir") + 1]!;
const at = (path: string) => join(import.meta.dir, path);

await Bun.build({
  entrypoints: [at("src/foo.ts")],
  target: "node",
  outdir: join(outdir, "foo"),
  naming: "index.js",
});
await Bun.build({
  entrypoints: [at("src/page.ts")],
  target: "browser",
  format: "iife",
  outdir,
});
await Bun.build({ entrypoints: [at("src/try.ts")], target: "node", outdir });
await cp(at("foo.d.ts"), join(outdir, "foo/index.d.ts"));
await Bun.write(
  join(outdir, "foo/package.json"),
  JSON.stringify({
    name: "foo",
    type: "module",
    main: "index.js",
    types: "index.d.ts",
  }),
);

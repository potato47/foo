// An example of a plugin for Foo, without any dependencies.
const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");
const { timingSafeEqual } = require("node:crypto");

// Foo decides the port, the secret and where the plugin may keep its files.
const { PORT, FOO_PLUGIN_SECRET: secret, FOO_PLUGIN_DATA: data } = process.env;
if (!PORT || !secret || !data) {
  console.error("Start this from Foo.");
  process.exit(1);
}

const file = path.join(data, "count.json");
let count = 0;
try {
  count = JSON.parse(fs.readFileSync(file, "utf8")).count;
} catch {
  // Nothing has been counted yet.
}

// Any program and any website can send requests to a local port. Only those of
// Foo contain the secret.
function isFromFoo(request) {
  const cookies = (request.headers.cookie ?? "").split("; ");
  const value = cookies.find((cookie) => cookie.startsWith("foo_secret="))?.slice("foo_secret=".length) ?? "";
  const [given, expected] = [Buffer.from(value), Buffer.from(secret)];
  return given.length === expected.length && timingSafeEqual(given, expected);
}

async function readJSON(request) {
  let body = "";
  for await (const chunk of request) body += chunk;
  return body ? JSON.parse(body) : {};
}

const interfaces = {
  "/api/get": () => ({ count }),
  "/api/add": ({ by = 1 }) => {
    // The status 4xx tells Foo that the caller is wrong, not the plugin.
    if (!Number.isInteger(by)) throw new RangeError("by must be an integer");
    count += by;
    fs.writeFileSync(file, JSON.stringify({ count }));
    return { count };
  },
};

const server = http.createServer(async (request, response) => {
  const send = (status, type, body) => {
    response.writeHead(status, { "Content-Type": `${type}; charset=utf-8` });
    response.end(body);
  };
  if (!isFromFoo(request)) return send(403, "text/plain", "Open this page in Foo.");
  if (request.method === "GET" && request.url === "/") {
    return send(200, "text/html", fs.readFileSync(path.join(__dirname, "index.html")));
  }
  const run = request.method === "POST" && interfaces[request.url];
  if (!run) return send(404, "text/plain", "Not found");
  try {
    send(200, "application/json", JSON.stringify(run(await readJSON(request))));
  } catch (error) {
    send(400, "text/plain", error.message);
  }
});

// Only this Mac can reach it.
server.listen(Number(PORT), "127.0.0.1", () => console.log(`Listening on ${PORT}`));
process.on("SIGTERM", () => process.exit(0));

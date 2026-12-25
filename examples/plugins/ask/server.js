// An example of a plugin that uses the AI models of Foo, without any dependencies.
const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");
const { spawn } = require("node:child_process");

// "permissions" in plugin.json adds FOO_CLI, the path of `foo`, and FOO_TOKEN, which `foo` reads itself.
const { PORT, FOO_PLUGIN_SECRET: secret, FOO_CLI: foo } = process.env;
if (!PORT || !secret || !foo) {
  console.error("Start this from Foo.");
  process.exit(1);
}

/** Runs `foo ai ask`. The question goes to standard input, because every program can see the arguments. */
function ask(question) {
  const child = spawn(foo, ["ai", "ask", "-"]);
  child.stdin.on("error", () => {});
  child.stdin.end(question);
  let problem = "";
  child.stderr.setEncoding("utf8").on("data", (text) => (problem += text));
  const finished = new Promise((resolve) => child.on("close", (status) => resolve({ status, problem })));
  return { child, finished };
}

async function readQuestion(request) {
  let body = "";
  for await (const chunk of request) body += chunk;
  const { question } = JSON.parse(body);
  if (typeof question !== "string" || !question.trim()) throw new RangeError("question must be a string");
  return question;
}

const server = http.createServer(async (request, response) => {
  const send = (status, type, body) => {
    response.writeHead(status, { "Content-Type": `${type}; charset=utf-8` });
    response.end(body);
  };
  const cookies = (request.headers.cookie ?? "").split("; ");
  if (!cookies.includes(`foo_secret=${secret}`)) return send(403, "text/plain", "Open this page in Foo.");
  if (request.method === "GET" && request.url === "/") {
    return send(200, "text/html", fs.readFileSync(path.join(__dirname, "index.html")));
  }
  if (request.method !== "POST" || !["/api/ask", "/api/stream"].includes(request.url)) {
    return send(404, "text/plain", "Not found");
  }

  let question;
  try {
    question = await readQuestion(request);
  } catch (error) {
    return send(400, "text/plain", error.message);
  }
  const { child, finished } = ask(question);
  // Ends the request to the model as well.
  response.on("close", () => child.kill());

  if (request.url === "/api/ask") {
    let answer = "";
    child.stdout.setEncoding("utf8").on("data", (text) => (answer += text));
    const { status, problem } = await finished;
    if (status === 0) send(200, "application/json", JSON.stringify({ answer: answer.trimEnd() }));
    else send(500, "text/plain", problem);
    return;
  }
  // The page shows the text while it arrives.
  response.writeHead(200, { "Content-Type": "text/plain; charset=utf-8" });
  child.stdout.pipe(response, { end: false });
  const { status, problem } = await finished;
  response.end(status === 0 ? "" : problem);
});

server.listen(Number(PORT), "127.0.0.1", () => console.log(`Listening on ${PORT}`));
process.on("SIGTERM", () => process.exit(0));

// Lets one Claude Code session use Claude models and OpenCode Go models.
//
//   - Models named `go-<id>` go to OpenCode Go's Anthropic API with the Go key.
//   - Everything else goes to Anthropic with the claude.ai login Claude Code sends,
//     so the login (and its connectors) stay as in plain `claude`.
//   - Claude Code lists a gateway's models only for API-key sessions, which would
//     drop the login. So the Go models are added to /model through a `modelPicker`
//     setting, written at startup from a cache file. The cache is refreshed in the
//     background and used by the next start; only the very first start waits (briefly).
//
// Usage: claude-go-proxy.mjs <command> [args...]   (the command is `claude` and its arguments)
// Env: OPENCODE_GO_KEY_FILE (the key), OPENCODE_GO_CACHE (the model list cache).
import fs from "node:fs";
import http from "node:http";
import https from "node:https";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";

const anthropic = new URL("https://api.anthropic.com");
const go = new URL("https://opencode.ai/inference/go");
export const prefix = "go-";

// Go also lists embedding and decision models, which cannot serve Claude Code.
export const isChatModel = (model) => model.type === "chat" && !/decision/.test(model.id);

// Go models behave like Sonnet to Claude Code, which does not know them: its
// prompt profile and defaults apply, and the row is offered. Claude Code cannot be
// told a window per model, so it assumes its own for them.
const behavesAs = "claude-sonnet-5-5";
const firstStartWaitMs = 2000;

export const pickerOptions = (list) =>
  list.filter(isChatModel).map((model) => ({
    model: prefix + model.id,
    label: `Go: ${model.name ?? model.id}`,
    description: "OpenCode Go",
    behavesAs,
  }));

function request(target, options, body) {
  return new Promise((resolve, reject) => {
    const req = https.request(
      { ...options, hostname: target.hostname, path: target.pathname.replace(/\/$/, "") + options.path },
      (res) => {
        const chunks = [];
        res.on("data", (chunk) => chunks.push(chunk));
        res.on("end", () => resolve({ status: res.statusCode, body: Buffer.concat(chunks).toString() }));
      },
    );
    req.on("error", reject);
    req.setTimeout(10_000, () => req.destroy(new Error("timeout")));
    req.end(body);
  });
}

// Go's models, newest from the network, otherwise from the cache file.
function goModels(key, cacheFile) {
  let list = [];
  try {
    list = JSON.parse(fs.readFileSync(cacheFile, "utf8"));
  } catch {} // No cache yet.
  const refresh = request(go, { path: "/v1/models", method: "GET", headers: { authorization: `Bearer ${key}` } })
    .then(({ status, body }) => {
      if (status !== 200) return list;
      list = JSON.parse(body).data.filter(isChatModel).map(({ id, name, type }) => ({ id, name, type }));
      fs.writeFileSync(cacheFile, JSON.stringify(list));
      return list;
    })
    .catch(() => list);
  return { current: () => list, refresh };
}

function proxy(req, res, target, headers, body) {
  const forwarded = https.request(
    {
      hostname: target.hostname,
      method: req.method,
      path: target.pathname.replace(/\/$/, "") + req.url,
      headers: { ...headers, host: target.host, "content-length": body.length },
    },
    (response) => {
      res.writeHead(response.statusCode ?? 502, response.headers);
      response.pipe(res);
    },
  );
  forwarded.on("error", (error) => {
    res.writeHead(502, { "content-type": "application/json" });
    res.end(JSON.stringify({ type: "error", error: { type: "api_error", message: error.message } }));
  });
  forwarded.end(body);
}

// Only Go gets the Go key; the login token goes only to Anthropic.
export function goHeaders(headers, key) {
  const { authorization, "x-api-key": apiKey, ...rest } = headers;
  return { ...rest, "x-api-key": key };
}

async function start([claude, ...args]) {
  const key = fs.readFileSync(process.env.OPENCODE_GO_KEY_FILE, "utf8").trim();
  const models = goModels(key, process.env.OPENCODE_GO_CACHE);
  const server = http.createServer((req, res) => {
    const chunks = [];
    req.on("data", (chunk) => chunks.push(chunk));
    req.on("end", async () => {
      let body = Buffer.concat(chunks);
      const route = req.url.split("?")[0];

      if (req.method === "POST" && route.startsWith("/v1/messages")) {
        try {
          const payload = JSON.parse(body.toString());
          if (typeof payload.model === "string" && payload.model.startsWith(prefix)) {
            payload.model = payload.model.slice(prefix.length);
            body = Buffer.from(JSON.stringify(payload));
            // Go routes by session and takes Claude Code's own session header.
            proxy(req, res, go, goHeaders(req.headers, key), body);
            return;
          }
        } catch {} // Not JSON we understand: Anthropic can answer it.
      }
      proxy(req, res, anthropic, req.headers, body);
    });
  });

  // The first start has no cache yet and waits briefly for Go; later starts do not.
  const list = models.current().length
    ? models.current()
    : await Promise.race([models.refresh, new Promise((resolve) => setTimeout(resolve, firstStartWaitMs, []))]);
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "claude-go-"));
  const settings = path.join(dir, "settings.json");
  fs.writeFileSync(settings, JSON.stringify({ modelPicker: { options: pickerOptions(list) } }));

  server.listen(0, "127.0.0.1", () => {
    const child = spawn(claude, ["--settings", settings, ...args], {
      stdio: "inherit",
      env: { ...process.env, ANTHROPIC_BASE_URL: `http://127.0.0.1:${server.address().port}` },
    });
    child.on("exit", (code, signal) => {
      fs.rmSync(dir, { recursive: true, force: true });
      process.exit(signal ? 1 : (code ?? 0));
    });
    child.on("error", (error) => {
      console.error(`claude-go: ${error.message}`);
      process.exit(1);
    });
  });
}

// Nothing is proxied when the module is imported rather than run.
if (import.meta.filename === process.argv[1]) start(process.argv.slice(2));

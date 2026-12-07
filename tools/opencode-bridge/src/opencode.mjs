import { spawn } from "node:child_process";

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

export class OpenCodeError extends Error {
  constructor(message, { status, body, path } = {}) {
    super(message);
    this.name = "OpenCodeError";
    this.status = status;
    this.body = body;
    this.path = path;
  }
}

export function truncate(value, max) {
  const text = typeof value === "string" ? value : JSON.stringify(value);
  if (!text) return text;
  if (text.length <= max) return text;
  return `${text.slice(0, max)}\n… [truncated ${text.length - max} chars]`;
}

export function parseModel(value) {
  if (!value) return undefined;
  const raw = String(value).trim();
  if (!raw) return undefined;
  const slash = raw.indexOf("/");
  if (slash <= 0 || slash === raw.length - 1) {
    throw new Error(
      `Invalid model "${raw}". Use "providerID/modelID", for example "deepseek/deepseek-flash".`,
    );
  }
  return { providerID: raw.slice(0, slash), id: raw.slice(slash + 1) };
}

export function modelLabel(model) {
  if (!model) return undefined;
  if (typeof model === "string") return model;
  return `${model.providerID}/${model.id}${model.variant && model.variant !== "default" ? `#${model.variant}` : ""}`;
}

export class OpenCodeApi {
  constructor({ baseUrl, password, log }) {
    this.baseUrl = baseUrl.replace(/\/+$/, "");
    this.password = password || "";
    this.log = process.env.OPENCODE_BRIDGE_DEBUG === "1" ? log : undefined;
    this.authHeader = this.password
      ? `Basic ${Buffer.from(`opencode:${this.password}`).toString("base64")}`
      : undefined;
  }

  buildUrl(path, query) {
    const url = new URL(`${this.baseUrl}${path}`);
    if (query) {
      for (const [key, value] of Object.entries(query)) {
        if (value !== undefined && value !== null) {
          url.searchParams.set(key, String(value));
        }
      }
    }
    return url;
  }

  async request(method, path, { query, json, body, headers = {}, timeoutMs = 30_000 } = {}) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
      const url = this.buildUrl(path, query);
      if (this.log) this.log(`→ ${method} ${url.pathname}${url.search}`);
      const res = await fetch(url, {
        method,
        headers: {
          ...(this.authHeader ? { authorization: this.authHeader } : {}),
          ...(json !== undefined ? { "content-type": "application/json" } : {}),
          ...headers,
        },
        body: json !== undefined ? JSON.stringify(json) : body,
        signal: controller.signal,
      });
      const text = await res.text();
      if (!res.ok) {
        throw new OpenCodeError(
          `OpenCode ${method} ${path} failed with HTTP ${res.status}: ${truncate(text, 600)}`,
          { status: res.status, body: text, path },
        );
      }
      if (!text) return null;
      const contentType = res.headers.get("content-type") || "";
      return contentType.includes("application/json") ? JSON.parse(text) : text;
    } catch (error) {
      if (error.name === "AbortError") {
        throw new OpenCodeError(`OpenCode ${method} ${path} timed out after ${timeoutMs}ms`, { path });
      }
      if (error instanceof OpenCodeError) throw error;
      throw new OpenCodeError(
        `Could not reach OpenCode at ${this.baseUrl}: ${error.message}`,
        { path },
      );
    } finally {
      clearTimeout(timer);
    }
  }

  info() {
    return this.request("GET", "/api/info");
  }

  agents(directory) {
    return this.request("GET", "/api/agent", {
      query: directory ? { "location[directory]": directory } : undefined,
    });
  }

  models(directory) {
    return this.request("GET", "/api/model", {
      query: directory ? { "location[directory]": directory } : undefined,
    });
  }

  defaultModel(directory) {
    return this.request("GET", "/api/model/default", {
      query: directory ? { "location[directory]": directory } : undefined,
    });
  }

  activeSessions() {
    return this.request("GET", "/api/session/active");
  }

  listSessions({ limit = 10, search, directory } = {}) {
    return this.request("GET", "/api/session", {
      query: { limit, order: "desc", search, directory },
    });
  }

  getSession(sessionId) {
    return this.request("GET", `/api/session/${encodeURIComponent(sessionId)}`);
  }

  createSession({ directory, title, model, agent, permissions } = {}) {
    return this.request("POST", "/api/session", {
      json: {
        location: directory ? { directory } : undefined,
        title,
        model,
        agent,
        permissions,
      },
    });
  }

  prompt(sessionId, text) {
    return this.request("POST", `/api/session/${encodeURIComponent(sessionId)}/prompt`, {
      json: { text },
    });
  }

  messages(sessionId, { limit = 30, order = "desc", type } = {}) {
    return this.request("GET", `/api/session/${encodeURIComponent(sessionId)}/message`, {
      query: { limit, order, type },
    });
  }

  diff(sessionId, { from, to, context } = {}) {
    return this.request("GET", `/api/session/${encodeURIComponent(sessionId)}/diff`, {
      query: { from, to, context },
    });
  }

  interrupt(sessionId) {
    return this.request("POST", `/api/session/${encodeURIComponent(sessionId)}/interrupt`);
  }

  pendingPermissions(sessionId) {
    return this.request("GET", `/api/session/${encodeURIComponent(sessionId)}/permission`, {
      timeoutMs: 10_000,
    });
  }

  replyPermission(sessionId, requestId, decision, message) {
    return this.request(
      "POST",
      `/api/session/${encodeURIComponent(sessionId)}/permission/${encodeURIComponent(requestId)}/reply`,
      { json: { decision, message } },
    );
  }

  runShell(sessionId, command) {
    return this.request("POST", `/api/session/${encodeURIComponent(sessionId)}/shell`, {
      json: { command },
    });
  }

  async readFile(directory, path) {
    const encoded = path
      .split("/")
      .map((part) => encodeURIComponent(part))
      .join("/");
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 30_000);
    try {
      const res = await fetch(
        this.buildUrl(`/api/fs/read/${encoded}`, { "location[directory]": directory }),
        {
          headers: this.authHeader ? { authorization: this.authHeader } : {},
          signal: controller.signal,
        },
      );
      if (!res.ok) {
        const text = await res.text();
        throw new OpenCodeError(
          `OpenCode could not read ${path} (HTTP ${res.status}): ${truncate(text, 500)}`,
          { status: res.status, body: text },
        );
      }
      return Buffer.from(await res.arrayBuffer());
    } catch (error) {
      if (error instanceof OpenCodeError) throw error;
      throw new OpenCodeError(`Could not reach OpenCode at ${this.baseUrl}: ${error.message}`);
    } finally {
      clearTimeout(timer);
    }
  }

  writeFile(directory, path, content) {
    return this.request("POST", "/api/experimental/fs/write", {
      query: { path, "location[directory]": directory },
      body: content,
      headers: { "content-type": "application/octet-stream" },
    });
  }

  listDir(directory, path) {
    return this.request("GET", "/api/fs/list", {
      query: { path, "location[directory]": directory },
    });
  }

  findFiles(directory, query, { type, limit } = {}) {
    return this.request("GET", "/api/fs/find", {
      query: { query, type, limit, "location[directory]": directory },
    });
  }

  vcsInfo(directory) {
    return this.request("GET", "/api/vcs", {
      query: { "location[directory]": directory },
    });
  }

  vcsStatus(directory) {
    return this.request("GET", "/api/vcs/status", {
      query: { "location[directory]": directory },
    });
  }

  vcsDiff(directory, { mode = "working", base, context, untracked } = {}) {
    return this.request("GET", "/api/vcs/diff", {
      query: {
        mode,
        base,
        context,
        untracked,
        "location[directory]": directory,
      },
    });
  }

  shellCreate(directory, command, { cwd, timeout } = {}) {
    return this.request("POST", "/api/shell", {
      query: { "location[directory]": directory },
      json: { command, cwd, timeout },
      timeoutMs: 30_000,
    });
  }

  shellGet(directory, id) {
    return this.request("GET", `/api/shell/${encodeURIComponent(id)}`, {
      query: { "location[directory]": directory },
    });
  }

  shellOutput(directory, id) {
    return this.request("GET", `/api/shell/${encodeURIComponent(id)}/output`, {
      query: { "location[directory]": directory },
    });
  }
}

export async function runLocationShell(api, directory, command, { timeoutMs = 60_000, pollMs = 300 } = {}) {
  const created = await api.shellCreate(directory, command, { cwd: directory, timeout: timeoutMs });
  const id = created?.data?.id;
  if (!id) throw new Error("OpenCode did not return a shell id");

  const deadline = Date.now() + timeoutMs + 10_000;
  let info = created.data;
  while (info.status === "running" && Date.now() < deadline) {
    await sleep(pollMs);
    info = (await api.shellGet(directory, id))?.data ?? info;
  }

  let output = "";
  let truncated = false;
  try {
    const result = await api.shellOutput(directory, id);
    output = result?.data?.output ?? "";
    truncated = Boolean(result?.data?.truncated);
  } catch {
    // The process may have been cleaned up before its output could be read.
  }

  return {
    id,
    status: info.status,
    exit: info.exit,
    signal: info.signal,
    output,
    truncated,
    timedOut: info.status === "running",
  };
}

export class OpenCodeSupervisor {
  constructor({
    serverUrl,
    serverPassword,
    port = 4097,
    hostname = "127.0.0.1",
    bin = "opencode",
    log = () => {},
  }) {
    this.externalUrl = serverUrl;
    this.externalPassword = serverPassword;
    this.port = port;
    this.hostname = hostname;
    this.bin = bin;
    this.log = log;
    this.child = null;
    this.api = null;
    this.url = serverUrl ? serverUrl.replace(/\/+$/, "") : null;
    this.spawned = false;
  }

  async start() {
    if (this.externalUrl) {
      this.api = new OpenCodeApi({
        baseUrl: this.externalUrl,
        password: this.externalPassword,
        log: this.log,
      });
      try {
        const info = await this.api.info();
        this.log(`connected to OpenCode at ${this.externalUrl} (version ${info?.version ?? "?"})`);
      } catch (error) {
        throw new Error(
          `Could not connect to OPENCODE_SERVER_URL=${this.externalUrl}: ${error.message}\n` +
            `If the server was started by \`opencode serve\`, set OPENCODE_SERVER_PASSWORD to the password it printed.`,
        );
      }
      return this.api;
    }

    await this.#spawn();
    return this.api;
  }

  #spawn() {
    return new Promise((resolve, reject) => {
      const args = ["serve", "--port", String(this.port), "--hostname", this.hostname];
      const child = spawn(this.bin, args, { stdio: ["inherit", "pipe", "pipe"], env: process.env });
      this.child = child;
      this.spawned = true;

      let output = "";
      let settled = false;
      let password = "";
      const fail = (error) => {
        if (settled) return;
        settled = true;
        reject(error);
      };

      const onLine = (line) => {
        if (!line.trim()) return;
        const passwordMatch = line.match(/server password\s+(\S+)/);
        if (passwordMatch) {
          password = passwordMatch[1];
          return;
        }
        const listenMatch = line.match(/server listening on (http:\/\/\S+)/);
        if (listenMatch) this.url = listenMatch[1].replace(/\/+$/, "");
        if (this.log) this.log(`[opencode] ${line}`);
      };

      const bufferLines = (data) => {
        output += data.toString();
        if (output.length > 20_000) output = output.slice(-20_000);
        let index;
        while ((index = output.indexOf("\n")) !== -1) {
          const line = output.slice(0, index).replace(/\r$/, "");
          output = output.slice(index + 1);
          onLine(line);
        }
      };

      child.stdout.on("data", bufferLines);
      child.stderr.on("data", bufferLines);

      child.on("error", (error) => {
        fail(
          new Error(
            `Failed to launch "${this.bin} serve": ${error.message}. Is the OpenCode CLI installed and on PATH?`,
          ),
        );
      });

      child.on("exit", (code, signal) => {
        const tail = truncate(output.trim(), 1500);
        const hint =
          /port|address|EADDRINUSE/i.test(tail)
            ? `\nThe port ${this.port} is probably already in use. Set OPENCODE_PORT to a free port, or reuse a running server with OPENCODE_SERVER_URL + OPENCODE_SERVER_PASSWORD.`
            : "";
        if (!settled) {
          fail(new Error(`opencode serve exited before it was ready (code ${code}, signal ${signal}).${tail ? `\n${tail}` : ""}${hint}`));
        } else if (this.child === child) {
          this.log(`[opencode] server exited (code ${code}, signal ${signal})`);
        }
      });

      const readyFor = async () => {
        try {
          if (!this.url) this.url = `http://${this.hostname}:${this.port}`;
          this.api = new OpenCodeApi({ baseUrl: this.url, password, log: this.log });
          const info = await this.#waitUntilReady(25_000);
          if (settled) return;
          settled = true;
          this.log(`started opencode serve on ${this.url} (version ${info?.version ?? "?"})`);
          resolve(this.api);
        } catch (error) {
          fail(error);
        }
      };

      const pollPassword = async () => {
        const deadline = Date.now() + 25_000;
        while (Date.now() < deadline) {
          if (password) return readyFor();
          if (child.exitCode !== null) return;
          await sleep(100);
        }
        fail(
          new Error(
            `opencode serve did not report a password within 25s.${output ? `\n${truncate(output.trim(), 1000)}` : ""}`,
          ),
        );
      };
      pollPassword();
    });
  }

  async #waitUntilReady(timeoutMs) {
    const deadline = Date.now() + timeoutMs;
    let lastError;
    while (Date.now() < deadline) {
      try {
        const info = await this.api.info();
        if (info) return info;
      } catch (error) {
        lastError = error;
      }
      await sleep(250);
    }
    throw new Error(
      `OpenCode server at ${this.url} did not answer /api/info within ${timeoutMs}ms` +
        (lastError ? `: ${lastError.message}` : ""),
    );
  }

  async stop() {
    if (!this.spawned || !this.child || this.child.exitCode !== null) return;
    const child = this.child;
    child.kill("SIGTERM");
    const timer = setTimeout(() => {
      if (child.exitCode === null) child.kill("SIGKILL");
    }, 3_000);
    timer.unref?.();
  }

  isRunning() {
    if (!this.api) return false;
    if (this.externalUrl) return true;
    return this.child !== null && this.child.exitCode === null;
  }
}

export async function waitForTurn(api, sessionId, afterTime, timeoutMs, { pollMs = 1_500 } = {}) {
  const deadline = Date.now() + timeoutMs;
  let lastMessages = [];
  for (;;) {
    const latest = await api.messages(sessionId, { limit: 50, order: "desc" });
    lastMessages = latest?.data ?? [];
    const idle = lastMessages.find(
      (message) => message.type === "idle" && message.time.created >= afterTime,
    );
    if (idle) return { kind: "idle", idle, messages: lastMessages };

    const permissions = await api.pendingPermissions(sessionId).catch(() => null);
    if (permissions?.data?.length) {
      return { kind: "permission", permissions: permissions.data, messages: lastMessages };
    }

    if (Date.now() >= deadline) {
      return { kind: "timeout", messages: lastMessages };
    }
    await sleep(pollMs);
  }
}

const MAX_REPLY = 40_000;

export function collectTurn(messages, afterTime) {
  const turn = (messages ?? [])
    .filter((message) => message.time?.created >= afterTime)
    .sort((a, b) => a.time.created - b.time.created);

  const idle = [...turn].reverse().find((message) => message.type === "idle");
  const assistant = turn.filter((message) => message.type === "assistant");
  const tools = [];
  let reply = "";
  let cost = 0;
  let tokens = { input: 0, output: 0, reasoning: 0, cacheRead: 0, cacheWrite: 0 };
  let model;
  let finish;
  const errors = [];

  for (const message of assistant) {
    model = message.model ?? model;
    finish = message.finish ?? finish;
    cost += message.cost ?? 0;
    if (message.tokens) {
      tokens.input += message.tokens.input ?? 0;
      tokens.output += message.tokens.output ?? 0;
      tokens.reasoning += message.tokens.reasoning ?? 0;
      tokens.cacheRead += message.tokens.cache?.read ?? 0;
      tokens.cacheWrite += message.tokens.cache?.write ?? 0;
    }
    if (message.error) errors.push(message.error.message ?? String(message.error));
    for (const part of message.content ?? []) {
      if (part.type === "text" && part.text?.trim()) {
        reply += `${reply ? "\n\n" : ""}${part.text.trim()}`;
      } else if (part.type === "tool") {
        tools.push({
          name: part.name,
          status: part.state?.status,
          input: part.state?.input ? truncate(JSON.stringify(part.state.input), 500) : undefined,
          error: part.state?.error?.message,
        });
      }
    }
  }

  const shell = turn
    .filter((message) => message.type === "shell")
    .map((message) => ({
      command: message.command,
      status: message.status,
      exit: message.exit,
      output: truncate(message.output?.output ?? "", 4_000),
    }));

  if (idle?.error) errors.push(idle.error.message ?? String(idle.error));

  return {
    reply: reply ? truncate(reply, MAX_REPLY) : "",
    tools,
    shell,
    model: modelLabel(model),
    finish,
    outcome: idle?.outcome,
    error: errors.length ? truncate(errors.join("\n"), 2_000) : undefined,
    cost_usd: Number(cost.toFixed(6)) || 0,
    tokens,
  };
}

export function summarizeMessage(message) {
  const base = { type: message.type, at: message.time?.created };
  switch (message.type) {
    case "user":
      return { ...base, text: truncate(message.text ?? "", 4_000) };
    case "assistant": {
      const text = (message.content ?? [])
        .filter((part) => part.type === "text")
        .map((part) => part.text)
        .join("")
        .trim();
      return {
        ...base,
        text: text ? truncate(text, 8_000) : undefined,
        tools: (message.content ?? [])
          .filter((part) => part.type === "tool")
          .map((part) => ({
            name: part.name,
            status: part.state?.status,
            input: part.state?.input ? truncate(JSON.stringify(part.state.input), 400) : undefined,
            output:
              part.state?.content
                ?.map((content) => content.text ?? "")
                .filter(Boolean)
                .join("\n")
                .slice(0, 800) || undefined,
            error: part.state?.error?.message,
          })),
        model: modelLabel(message.model),
        finish: message.finish,
        error: message.error?.message,
      };
    }
    case "shell":
      return {
        ...base,
        command: message.command,
        status: message.status,
        exit: message.exit,
        output: truncate(message.output?.output ?? "", 8_000),
      };
    case "idle":
      return { ...base, outcome: message.outcome, error: message.error?.message };
    default:
      return base;
  }
}

export function summarizeSession(session) {
  return {
    id: session.id,
    title: session.title,
    directory: session.location?.directory,
    agent: session.agent,
    model: modelLabel(session.model),
    outcome: session.outcome,
    cost_usd: Number((session.cost ?? 0).toFixed(6)),
    created_at: session.time?.created,
    updated_at: session.time?.updated,
    archived: session.time?.archived ? true : undefined,
  };
}

#!/usr/bin/env node
import { createServer } from "node:http";
import { randomUUID, timingSafeEqual } from "node:crypto";
import { realpathSync, statSync } from "node:fs";
import { delimiter, isAbsolute, resolve, sep } from "node:path";
import { bridgeConfigPath, readBridgeConfig, watchBridgeConfig } from "./bridgeConfig.mjs";
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/streamableHttp.js";
import { isInitializeRequest } from "@modelcontextprotocol/sdk/types.js";
import { OpenCodeSupervisor } from "./opencode.mjs";
import { stopAllProcesses } from "./processes.mjs";
import { instructions, registerTools } from "./tools.mjs";

const VERSION = "0.1.0";
const MAX_BODY_BYTES = 16 * 1024 * 1024;

function log(message) {
  process.stderr.write(`[opencode-bridge] ${message}\n`);
}

function readNumber(name, fallback) {
  const raw = process.env[name];
  if (!raw) return fallback;
  const value = Number(raw);
  if (!Number.isFinite(value) || value <= 0) {
    throw new Error(`${name} must be a positive number, got "${raw}"`);
  }
  return value;
}

function canonicalizeRoots(entries, label) {
  const allowed = [];
  for (const entry of entries) {
    if (typeof entry !== "string" || !entry.trim()) continue;
    const value = entry.trim();
    if (!isAbsolute(value)) {
      log(`warning: ${label} entry is not absolute, skipping: ${value}`);
      continue;
    }
    try {
      const canonical = realpathSync(value);
      if (!statSync(canonical).isDirectory()) {
        log(`warning: ${label} entry is not a directory, skipping: ${value}`);
        continue;
      }
      if (!allowed.includes(canonical)) allowed.push(canonical);
    } catch {
      log(`warning: ${label} entry does not exist, skipping: ${value}`);
    }
  }
  return allowed;
}

function withDefaultRoot(allowed, defaultDirectory) {
  const covered = allowed.some(
    (root) => defaultDirectory === root || defaultDirectory.startsWith(`${root}${sep}`),
  );
  if (!covered) allowed.unshift(defaultDirectory);
  return allowed;
}

function loadConfig() {
  const requestedDefault = resolve(
    process.env.OPENCODE_DEFAULT_DIRECTORY || process.cwd(),
  );
  if (!isAbsolute(requestedDefault)) {
    throw new Error(`OPENCODE_DEFAULT_DIRECTORY must be absolute: ${requestedDefault}`);
  }
  let info;
  try {
    info = statSync(requestedDefault);
  } catch {
    info = null;
  }
  if (!info?.isDirectory()) {
    throw new Error(`OPENCODE_DEFAULT_DIRECTORY is not a directory: ${requestedDefault}`);
  }
  const defaultDirectory = realpathSync(requestedDefault);
  const rawEnvRoots = (process.env.OPENCODE_ALLOWED_DIRECTORIES || "")
    .split(delimiter)
    .map((entry) => entry.trim())
    .filter(Boolean);
  const envAllowedDirectories = canonicalizeRoots(
    rawEnvRoots,
    "OPENCODE_ALLOWED_DIRECTORIES",
  );
  const fileRoots = readBridgeConfig();
  const fileConfigured = fileRoots !== null;
  const source = fileConfigured
    ? (fileRoots.length ? fileRoots : [defaultDirectory])
    : envAllowedDirectories.length
      ? envAllowedDirectories
      : [defaultDirectory];
  const allowedDirectories = withDefaultRoot(
    canonicalizeRoots(
      source,
      fileConfigured ? `bridge config ${bridgeConfigPath()}` : "OPENCODE_ALLOWED_DIRECTORIES",
    ),
    defaultDirectory,
  );
  if (!allowedDirectories.length) {
    throw new Error("No usable workspace directories are configured");
  }

  return {
    mcpHost: process.env.OPENCODE_BRIDGE_HOST || "127.0.0.1",
    mcpPort: readNumber("OPENCODE_BRIDGE_PORT", 19503),
    mcpToken: process.env.OPENCODE_BRIDGE_TOKEN || "",
    stateless: process.env.OPENCODE_BRIDGE_STATELESS === "1",
    serverUrl: process.env.OPENCODE_SERVER_URL || "",
    serverPassword: process.env.OPENCODE_SERVER_PASSWORD || "",
    opencodePort: readNumber("OPENCODE_PORT", 4097),
    opencodeBin: process.env.OPENCODE_BIN || "opencode",
    defaultDirectory,
    allowedDirectories,
    envAllowedDirectories,
    bridgeConfigPath: bridgeConfigPath(),
    defaultModel: process.env.OPENCODE_MODEL || undefined,
    defaultAgent: process.env.OPENCODE_AGENT || undefined,
    promptTimeoutMs: readNumber("OPENCODE_PROMPT_TIMEOUT_MS", 45_000),
    sessionTtlMs: readNumber("OPENCODE_BRIDGE_SESSION_TTL_MS", 30 * 60_000),
    sessionSweepMs: readNumber("OPENCODE_BRIDGE_SESSION_SWEEP_MS", 60_000),
    maxSessions: readNumber("OPENCODE_BRIDGE_MAX_SESSIONS", 200),
  };
}

function readBody(req) {
  return new Promise((resolvePromise, reject) => {
    const chunks = [];
    let size = 0;
    req.on("data", (chunk) => {
      size += chunk.length;
      if (size > MAX_BODY_BYTES) {
        reject(new Error(`Request body larger than ${MAX_BODY_BYTES} bytes`));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on("end", () => resolvePromise(Buffer.concat(chunks)));
    req.on("error", reject);
  });
}

function jsonRpcError(res, status, code, message) {
  res.writeHead(status, { "content-type": "application/json" });
  res.end(JSON.stringify({ jsonrpc: "2.0", error: { code, message }, id: null }));
}

function tokenMatches(expected, provided) {
  const a = Buffer.from(expected);
  const b = Buffer.from(provided ?? "");
  return a.length === b.length && timingSafeEqual(a, b);
}

async function main() {
  const config = loadConfig();

  const supervisor = new OpenCodeSupervisor({
    serverUrl: config.serverUrl,
    serverPassword: config.serverPassword,
    port: config.opencodePort,
    bin: config.opencodeBin,
    log: (line) => log(line),
  });

  const api = await supervisor.start();
  const ctx = { config, supervisor, api };

  const stopWatchingConfig = watchBridgeConfig((roots) => {
    const fallback = config.envAllowedDirectories.length
      ? config.envAllowedDirectories
      : [config.defaultDirectory];
    const next = withDefaultRoot(
      canonicalizeRoots(roots ?? fallback, roots ? "bridge config" : "OPENCODE_ALLOWED_DIRECTORIES"),
      config.defaultDirectory,
    );
    if (!next.length) return;
    config.allowedDirectories = next;
    log(`allowed workspace roots updated: ${next.join(", ")}`);
  });
  process.on("exit", () => stopWatchingConfig());

  const serverInstructions = instructions(ctx);
  const buildMcpServer = () => {
    const server = new McpServer(
      { name: "opencode-bridge", version: VERSION },
      { instructions: serverInstructions },
    );
    registerTools(server, ctx);
    return server;
  };

  /** @type {Map<string, {server: McpServer, transport: StreamableHTTPServerTransport, lastUsed: number}>} */
  const sessions = new Map();

  const httpServer = createServer(async (req, res) => {
    const requestUrl = new URL(req.url || "/", `http://${req.headers.host || "localhost"}`);

    if (requestUrl.pathname === "/healthz") {
      res.writeHead(200, { "content-type": "application/json" });
      res.end(
        JSON.stringify({
          ok: true,
          bridge: VERSION,
          opencode: { url: supervisor.url, ready: supervisor.isRunning() },
          sessions: sessions.size,
        }),
      );
      return;
    }

    if (requestUrl.pathname === "/") {
      res.writeHead(200, { "content-type": "text/plain; charset=utf-8" });
      res.end(
        [
          `opencode-bridge ${VERSION}`,
          `MCP endpoint: http://${config.mcpHost}:${config.mcpPort}/mcp`,
          `Health: http://${config.mcpHost}:${config.mcpPort}/healthz`,
          `Workspace: ${config.defaultDirectory}`,
        ].join("\n"),
      );
      return;
    }

    if (requestUrl.pathname !== "/mcp") {
      jsonRpcError(res, 404, -32601, "Not found. The MCP endpoint is /mcp.");
      return;
    }

    const auth = req.headers.authorization || "";
    if (config.mcpToken) {
      const expected = `Bearer ${config.mcpToken}`;
      if (!tokenMatches(expected, auth)) {
        res.setHeader("www-authenticate", "Bearer");
        jsonRpcError(res, 401, -32001, "Unauthorized");
        return;
      }
    }

    if (req.method === "GET") {
      if (config.stateless) {
        jsonRpcError(res, 405, -32000, "This bridge runs in stateless mode; GET is not supported.");
        return;
      }
      const sessionId = req.headers["mcp-session-id"];
      const entry = typeof sessionId === "string" ? sessions.get(sessionId) : undefined;
      if (!entry) {
        jsonRpcError(res, 400, -32000, "Missing or unknown mcp-session-id header.");
        return;
      }
      entry.lastUsed = Date.now();
      try {
        await entry.transport.handleRequest(req, res);
      } catch (error) {
        log(`request failed: ${error.stack || error.message}`);
        if (!res.headersSent) jsonRpcError(res, 500, -32603, `Internal error: ${error.message}`);
      }
      return;
    }

    if (req.method === "DELETE") {
      if (config.stateless) {
        jsonRpcError(res, 405, -32000, "This bridge runs in stateless mode; DELETE is not supported.");
        return;
      }
      const sessionId = req.headers["mcp-session-id"];
      const entry = typeof sessionId === "string" ? sessions.get(sessionId) : undefined;
      if (!entry) {
        jsonRpcError(res, 404, -32000, "Unknown mcp-session-id header.");
        return;
      }
      entry.lastUsed = Date.now();
      try {
        await entry.transport.handleRequest(req, res);
      } catch (error) {
        log(`request failed: ${error.stack || error.message}`);
        if (!res.headersSent) jsonRpcError(res, 500, -32603, `Internal error: ${error.message}`);
      }
      sessions.delete(sessionId);
      return;
    }

    if (req.method !== "POST") {
      res.setHeader("allow", "GET, POST, DELETE");
      jsonRpcError(res, 405, -32000, "Method not allowed.");
      return;
    }

    let body;
    try {
      const raw = await readBody(req);
      body = raw.length ? JSON.parse(raw.toString("utf8")) : undefined;
    } catch (error) {
      jsonRpcError(res, 400, -32700, `Invalid JSON body: ${error.message}`);
      return;
    }

    if (config.stateless) {
      let server;
      let transport;
      try {
        server = buildMcpServer();
        transport = new StreamableHTTPServerTransport({
          sessionIdGenerator: undefined,
          enableJsonResponse: true,
        });
        await server.connect(transport);
        res.on("close", () => {
          transport.close().catch(() => {});
          server.close().catch(() => {});
        });
        await transport.handleRequest(req, res, body);
      } catch (error) {
        log(`request failed: ${error.stack || error.message}`);
        if (!res.headersSent) {
          jsonRpcError(res, 500, -32603, `Internal error: ${error.message}`);
        }
      }
      return;
    }

    const sessionId = req.headers["mcp-session-id"];
    const existing = typeof sessionId === "string" ? sessions.get(sessionId) : undefined;

    if (existing) {
      existing.lastUsed = Date.now();
      try {
        await existing.transport.handleRequest(req, res, body);
      } catch (error) {
        log(`request failed: ${error.stack || error.message}`);
        if (!res.headersSent) {
          jsonRpcError(res, 500, -32603, `Internal error: ${error.message}`);
        }
      }
      return;
    }

    const requests = Array.isArray(body) ? body : [body];
    const initializing = requests.some((message) => isInitializeRequest(message));
    if (!initializing) {
      if (typeof sessionId === "string" && sessionId) {
        jsonRpcError(res, 404, -32000, "Unknown or expired mcp-session-id.");
      } else {
        jsonRpcError(res, 400, -32000, "Bad Request: missing mcp-session-id and not an initialize request.");
      }
      return;
    }

    const entry = {};
    const transport = new StreamableHTTPServerTransport({
      sessionIdGenerator: () => randomUUID(),
      enableJsonResponse: true,
      onsessioninitialized: (id) => {
        entry.lastUsed = Date.now();
        sessions.set(id, entry);
        log(`MCP session started: ${id} (${sessions.size} open)`);
      },
      onsessionclosed: (id) => {
        sessions.delete(id);
        log(`MCP session closed: ${id} (${sessions.size} open)`);
      },
    });
    const server = buildMcpServer();
    entry.server = server;
    entry.transport = transport;
    transport.onclose = () => {
      const id = transport.sessionId;
      if (id) sessions.delete(id);
    };

    try {
      await server.connect(transport);
      await transport.handleRequest(req, res, body);
    } catch (error) {
      log(`initialization failed: ${error.stack || error.message}`);
      sessions.delete(transport.sessionId ?? "");
      if (!res.headersSent) {
        jsonRpcError(res, 500, -32603, `Initialization failed: ${error.message}`);
      }
    }
  });

  const sessionSweeper = setInterval(() => {
    const now = Date.now();
    for (const [id, entry] of [...sessions]) {
      if (now - (entry.lastUsed ?? 0) > config.sessionTtlMs) {
        entry.server.close().catch(() => {});
        sessions.delete(id);
        log(`closed idle MCP session: ${id} (${sessions.size} open)`);
      }
    }
    if (sessions.size > config.maxSessions) {
      const oldest = [...sessions.entries()].sort(
        (a, b) => (a[1].lastUsed ?? 0) - (b[1].lastUsed ?? 0),
      );
      for (const [id, entry] of oldest.slice(0, sessions.size - config.maxSessions)) {
        entry.server.close().catch(() => {});
        sessions.delete(id);
        log(`closed oldest MCP session: ${id} (${sessions.size} open)`);
      }
    }
  }, config.sessionSweepMs);
  sessionSweeper.unref?.();

  httpServer.on("error", (error) => {
    if (error.code === "EADDRINUSE") {
      log(
        `port ${config.mcpPort} is already in use. Set OPENCODE_BRIDGE_PORT to a free port.`,
      );
    } else {
      log(`HTTP server error: ${error.stack || error.message}`);
    }
    shutdown(1);
  });

  let shuttingDown = false;
  const shutdown = (code = 0) => {
    if (shuttingDown) return;
    shuttingDown = true;
    log("shutting down");
    clearInterval(sessionSweeper);
    httpServer.close();
    stopAllProcesses();
    for (const entry of sessions.values()) {
      entry.server.close().catch(() => {});
    }
    sessions.clear();
    supervisor
      .stop()
      .catch(() => {})
      .finally(() => process.exit(code));
  };

  process.on("SIGINT", () => shutdown(0));
  process.on("SIGTERM", () => shutdown(0));
  process.on("unhandledRejection", (error) => {
    log(`unhandled rejection: ${error?.stack || error}`);
  });

  httpServer.listen(config.mcpPort, config.mcpHost, () => {
    log(`listening on http://${config.mcpHost}:${config.mcpPort}/mcp`);
    log(`workspace: ${config.defaultDirectory}`);
    log(`model: ${config.defaultModel || "(OpenCode default)"}`);
    log(`allowed roots: ${config.allowedDirectories.join(", ")}`);
    log(
      config.mcpToken
        ? "bearer token: required (OPENCODE_BRIDGE_TOKEN is set)"
        : "bearer token: not required (loopback only — keep it that way)",
    );
    log("add this URL as the MCP server URL in MCP Tunnel");
  });
}

main().catch((error) => {
  log(`fatal: ${error.stack || error.message}`);
  process.exit(1);
});

import { spawn } from "node:child_process";
import { createWriteStream } from "node:fs";
import { mkdir, readFile, stat } from "node:fs/promises";
import { randomUUID } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";

const MAX_RUNNING = 10;
const MAX_ENTRIES = 20;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/** @type {Map<string, any>} */
const processes = new Map();
let logDirectory = null;

async function ensureLogDirectory() {
  if (!logDirectory) {
    logDirectory = join(tmpdir(), "opencode-bridge", "processes");
    await mkdir(logDirectory, { recursive: true, mode: 0o700 });
  }
  return logDirectory;
}

async function tailFile(path, maxBytes) {
  try {
    const info = await stat(path);
    const start = Math.max(0, info.size - maxBytes);
    const buffer = await readFile(path);
    return buffer.subarray(start).toString("utf8");
  } catch {
    return "";
  }
}

function isRunning(entry) {
  return entry.status === "running" && entry.exitCode === null && entry.signal === null;
}

function publicEntry(entry) {
  return {
    id: entry.id,
    name: entry.name,
    command: entry.command,
    directory: entry.directory,
    pid: entry.pid,
    status: entry.status,
    exit_code: entry.exitCode,
    signal: entry.signal,
    started_at: entry.startedAt,
    log_file: entry.logPath,
  };
}

function prune() {
  const finished = [...processes.values()]
    .filter((entry) => !isRunning(entry))
    .sort((a, b) => b.startedAt - a.startedAt);
  for (const entry of finished.slice(MAX_ENTRIES)) {
    processes.delete(entry.id);
  }
}

export async function startProcess({ command, directory, name, waitMs = 2_000 }) {
  const running = [...processes.values()].filter(isRunning).length;
  if (running >= MAX_RUNNING) {
    throw new Error(
      `Already running ${running} background processes (max ${MAX_RUNNING}). Stop one with workspace_process_stop first.`,
    );
  }

  const directoryForLogs = await ensureLogDirectory();
  const id = `proc_${randomUUID().slice(0, 8)}`;
  const logPath = join(directoryForLogs, `${id}.log`);
  const stream = createWriteStream(logPath, { flags: "a", mode: 0o600 });

  const child = spawn(command, {
    cwd: directory,
    shell: true,
    detached: process.platform !== "win32",
    env: process.env,
    stdio: ["ignore", "pipe", "pipe"],
  });

  const entry = {
    id,
    name: name?.trim() || command.slice(0, 60),
    command,
    directory,
    pid: child.pid,
    logPath,
    status: "running",
    exitCode: null,
    signal: null,
    startedAt: Date.now(),
    child,
    stream,
    done: null,
  };

  child.stdout.pipe(stream, { end: false });
  child.stderr.pipe(stream, { end: false });

  entry.done = new Promise((resolve) => {
    child.on("exit", (code, signal) => {
      entry.status = code === 0 ? "exited" : signal ? "stopped" : "failed";
      entry.exitCode = code;
      entry.signal = signal;
      stream.end();
      resolve();
    });
    child.on("error", (error) => {
      entry.status = "failed";
      entry.error = error.message;
      stream.write(`\n[bridge] failed to start: ${error.message}\n`);
      stream.end();
      resolve();
    });
  });

  processes.set(id, entry);
  prune();

  await Promise.race([entry.done, sleep(Math.max(0, Math.min(waitMs, 10_000)))]);
  const output = await tailFile(logPath, 12_000);

  return {
    ...publicEntry(entry),
    still_running: isRunning(entry),
    output,
    hint: isRunning(entry)
      ? "Call workspace_process_logs with wait_for to wait for a readiness line, and workspace_process_stop when done."
      : "The process already exited. Read the output above; use opencode_shell for one-shot commands.",
  };
}

export function getProcess(id) {
  return processes.get(id);
}

export async function readProcess(id, { maxBytes = 20_000 } = {}) {
  const entry = processes.get(id);
  if (!entry) throw new Error(`Unknown process id: ${id}`);
  return {
    ...publicEntry(entry),
    output: await tailFile(entry.logPath, Math.max(1_000, Math.min(maxBytes, 200_000))),
  };
}

export async function listProcesses() {
  return [...processes.values()]
    .sort((a, b) => b.startedAt - a.startedAt)
    .map(publicEntry);
}

export async function waitForOutput(id, { needle, timeoutMs = 15_000 }) {
  const entry = processes.get(id);
  if (!entry) throw new Error(`Unknown process id: ${id}`);
  const deadline = Date.now() + Math.max(0, Math.min(timeoutMs, 120_000));
  let output = "";

  for (;;) {
    output = await tailFile(entry.logPath, 200_000);
    const matched = needle ? output.includes(needle) : false;
    if (matched || !isRunning(entry) || Date.now() >= deadline) {
      return {
        ...publicEntry(entry),
        matched,
        timed_out: !matched && isRunning(entry),
        output: output.slice(-80_000),
      };
    }
    await sleep(400);
  }
}

function signalTree(entry, signal) {
  const pid = entry.pid;
  if (!pid) return;
  try {
    if (process.platform === "win32") {
      spawn("taskkill", ["/pid", String(pid), "/T", "/F"], { stdio: "ignore" });
    } else {
      process.kill(-pid, signal);
    }
  } catch {
    try {
      entry.child.kill(signal);
    } catch {
      // Already gone.
    }
  }
}

export async function stopProcess(id, { force = false, timeoutMs = 5_000 } = {}) {
  const entry = processes.get(id);
  if (!entry) throw new Error(`Unknown process id: ${id}`);
  if (!isRunning(entry)) {
    return { ...publicEntry(entry), output: await tailFile(entry.logPath, 12_000) };
  }

  signalTree(entry, force ? "SIGKILL" : "SIGTERM");
  await Promise.race([entry.done, sleep(timeoutMs)]);

  if (isRunning(entry)) {
    signalTree(entry, "SIGKILL");
    await Promise.race([entry.done, sleep(2_000)]);
  }

  return {
    ...publicEntry(entry),
    output: await tailFile(entry.logPath, 12_000),
  };
}

export function stopAllProcesses() {
  for (const entry of processes.values()) {
    if (isRunning(entry)) signalTree(entry, "SIGTERM");
  }
}

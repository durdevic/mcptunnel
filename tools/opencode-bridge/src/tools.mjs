import { mkdtemp, realpath, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, dirname, isAbsolute, join, relative, resolve, sep } from "node:path";
import { z } from "zod";
import { createTwoFilesPatch } from "diff";
import {
  collectTurn,
  modelLabel,
  parseModel,
  runLocationShell,
  summarizeMessage,
  summarizeSession,
  truncate,
  waitForTurn,
} from "./opencode.mjs";
import {
  listProcesses,
  readProcess,
  startProcess,
  stopProcess,
  waitForOutput,
} from "./processes.mjs";

const textResult = (data) => ({
  content: [{ type: "text", text: JSON.stringify(data, null, 2) }],
});

const errorResult = (error) => ({
  content: [{ type: "text", text: `Error: ${error?.message ?? String(error)}` }],
  isError: true,
});

const guard = (handler) => async (args) => {
  try {
    return await handler(args ?? {});
  } catch (error) {
    return errorResult(error);
  }
};

const sleep = (ms) => new Promise((resolvePromise) => setTimeout(resolvePromise, ms));

const gitCache = new Map();

async function gitInfo(ctx, directory) {
  const cached = gitCache.get(directory);
  if (cached && Date.now() - cached.at < 300_000 && !cached.git) return null;

  // OpenCode resolves a location lazily, so VCS lookups on a just-seen
  // directory can report an empty repository for a moment.
  for (let attempt = 0; attempt < 7; attempt += 1) {
    const data = (await ctx.api.vcsInfo(directory))?.data;
    if (data?.provider || data?.branch?.current) {
      gitCache.set(directory, { git: true, at: Date.now() });
      return data;
    }
    await sleep(500);
  }
  gitCache.set(directory, { git: false, at: Date.now() });
  return null;
}

function isWithin(child, root) {
  const rel = relative(root, child);
  return rel === "" || (rel !== ".." && !rel.startsWith(`..${sep}`) && !isAbsolute(rel));
}

async function resolveDirectory(ctx, requested) {
  const directory = (requested ?? "").trim() || ctx.config.defaultDirectory;
  if (!isAbsolute(directory)) {
    throw new Error(`Directory must be an absolute path: "${directory}"`);
  }
  const info = await stat(directory).catch(() => null);
  if (!info?.isDirectory()) {
    throw new Error(`Directory does not exist: ${directory}`);
  }
  const canonical = await realpath(directory);
  const allowed = ctx.config.allowedDirectories ?? [ctx.config.defaultDirectory];
  if (!allowed.some((root) => isWithin(canonical, root))) {
    throw new Error(
      `Directory is outside the allowed workspace roots: ${canonical}\n` +
        `Allowed roots: ${allowed.join(", ")}\n` +
        `Ask the user to add the path to OPENCODE_ALLOWED_DIRECTORIES and restart the bridge.`,
    );
  }
  return canonical;
}

async function canonicalizeTarget(candidate) {
  try {
    return await realpath(candidate);
  } catch {
    // The file (or some parents) may not exist yet. Resolve the nearest
    // existing ancestor so symlink escapes are still caught.
  }
  let parent = dirname(candidate);
  const parts = [basename(candidate)];
  while (parent !== dirname(parent)) {
    try {
      return join(await realpath(parent), ...parts);
    } catch {
      parts.unshift(basename(parent));
      parent = dirname(parent);
    }
  }
  return join(parent, ...parts);
}

async function resolveTargetPath(ctx, directory, path) {
  const candidate = isAbsolute(path) ? resolve(path) : resolve(directory, path);
  const canonical = await canonicalizeTarget(candidate);
  const allowed = ctx.config.allowedDirectories ?? [ctx.config.defaultDirectory];
  if (!allowed.some((root) => isWithin(canonical, root))) {
    throw new Error(
      `Path is outside the allowed workspace roots: ${canonical}\n` +
        `Allowed roots: ${allowed.join(", ")}\n` +
        `Ask the user to add the path to OPENCODE_ALLOWED_DIRECTORIES and restart the bridge.`,
    );
  }
  return canonical;
}

async function findGitRoot(start) {
  let directory = start;
  for (;;) {
    const marker = await stat(join(directory, ".git")).catch(() => null);
    if (marker) return directory;
    const parent = dirname(directory);
    if (parent === directory) return null;
    directory = parent;
  }
}

async function loadSessionDirectory(ctx, sessionId) {
  const session = await ctx.api.getSession(sessionId);
  const raw = session?.data?.location?.directory;
  const directory = raw ? await resolveDirectory(ctx, raw) : undefined;
  return { session: session?.data, directory };
}

function pendingPermissionSummary(permission) {
  return {
    request_id: permission.id,
    action: permission.action,
    resources: permission.resources,
    message: permission.message,
  };
}

function timeoutArg(value, fallbackMs, { maxSeconds = 900 } = {}) {
  if (value === undefined || value === null) return fallbackMs;
  const seconds = Number(value);
  if (!Number.isFinite(seconds) || seconds <= 0) {
    throw new Error("timeout_seconds must be a positive number");
  }
  return Math.min(seconds, maxSeconds) * 1_000;
}

export function registerTools(server, ctx) {
  server.registerTool(
    "opencode_status",
    {
      title: "OpenCode status",
      description:
        "Show the local OpenCode server version, available agents, enabled models, working directory, and sessions that are currently running. Call this first to discover valid model IDs and session IDs.",
      inputSchema: {},
      annotations: { readOnlyHint: true },
    },
    guard(async () => {
      const [info, active] = await Promise.all([
        ctx.api.info(),
        ctx.api.activeSessions().catch(() => ({ data: {} })),
      ]);
      // Load the location first: OpenCode returns an empty agent list if the
      // location's config is still being resolved in parallel.
      const models = await ctx.api.models(ctx.config.defaultDirectory);
      const agents = await ctx.api.agents(ctx.config.defaultDirectory);
      const enabledModels = (models?.data ?? [])
        .filter((model) => model.enabled !== false && (model.type ?? "chat") === "chat")
        .slice(0, 80)
        .map((model) => ({
          id: `${model.providerID}/${model.modelID ?? model.id}`,
          name: model.name,
          context: model.limit?.context,
        }));
      return textResult({
        opencode: {
          version: info?.version,
          url: ctx.config.serverUrl || ctx.supervisor?.url,
        },
        defaults: {
          directory: ctx.config.defaultDirectory,
          allowed_directories: ctx.config.allowedDirectories,
          model: ctx.config.defaultModel || undefined,
          agent: ctx.config.defaultAgent || undefined,
        },
        agents: (agents?.data ?? []).map((agent) => ({
          id: agent.id,
          name: agent.name,
          mode: agent.mode,
          description: agent.description,
        })),
        models: enabledModels,
        running_sessions: Object.keys(active?.data ?? {}),
      });
    }),
  );

  server.registerTool(
    "opencode_list_sessions",
    {
      title: "List OpenCode sessions",
      description:
        "List recent OpenCode coding sessions, optionally filtered by a text search or working directory. Use a returned id as session_id to continue that conversation with opencode_prompt.",
      inputSchema: {
        limit: z.number().int().min(1).max(50).optional().describe("How many sessions to return (default 10)."),
        search: z.string().optional().describe("Text to search for in session titles."),
        directory: z.string().optional().describe("Only sessions whose working directory matches this absolute path."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ limit, search, directory }) => {
      const response = await ctx.api.listSessions({
        limit: limit ?? 10,
        search,
        directory: directory ? await resolveDirectory(ctx, directory) : undefined,
      });
      return textResult({
        sessions: (response?.data ?? []).map(summarizeSession),
        next_cursor: response?.cursor?.next ?? undefined,
      });
    }),
  );

  server.registerTool(
    "opencode_prompt",
    {
      title: "Ask OpenCode to edit code",
      description:
        "Send a coding task to the local OpenCode agent and wait for it to finish. OpenCode is a full coding agent: it can read and edit files, run commands, and run tests in the chosen working directory. Reuse the returned session_id for follow-up work in the same conversation. Returns the agent's final reply, the tool calls it made, the outcome, and any pending permission requests.",
      inputSchema: {
        prompt: z.string().min(1).describe("What you want OpenCode to do, in natural language."),
        session_id: z
          .string()
          .optional()
          .describe("Existing OpenCode session ID to continue. Omit to start a new session."),
        directory: z
          .string()
          .optional()
          .describe("Absolute working directory for a new session. Defaults to the bridge's configured directory."),
        model: z
          .string()
          .optional()
          .describe('Model as "providerID/modelID" (for example "deepseek/deepseek-flash"). See opencode_status for valid IDs.'),
        agent: z
          .string()
          .optional()
          .describe('Agent ID, for example "build" or "plan" (defaults to OpenCode\'s default).'),
        timeout_seconds: z
          .number()
          .optional()
          .describe("Maximum time to wait for the agent (default 45, max 900). On timeout the session keeps running; call opencode_wait instead of resending the prompt."),
      },
    },
    guard(async ({ prompt, session_id, directory, model, agent, timeout_seconds }) => {
      const timeoutMs = timeoutArg(timeout_seconds, ctx.config.promptTimeoutMs);
      let sessionId = session_id?.trim();
      let workingDirectory;
      let created = false;

      if (sessionId) {
        const loaded = await loadSessionDirectory(ctx, sessionId);
        workingDirectory = loaded.directory;
        if (directory) {
          const requested = await resolveDirectory(ctx, directory);
          if (requested !== workingDirectory) {
            throw new Error(
              `Session ${sessionId} runs in ${workingDirectory}, not ${requested}. Omit directory or start a new session.`,
            );
          }
        }
      } else {
        workingDirectory = await resolveDirectory(ctx, directory);
        const title = `ChatGPT: ${prompt.replace(/\s+/g, " ").trim().slice(0, 60)}`;
        const createdSession = await ctx.api.createSession({
          directory: workingDirectory,
          title,
          model: parseModel(model ?? ctx.config.defaultModel),
          agent: agent ?? ctx.config.defaultAgent ?? undefined,
        });
        sessionId = createdSession?.data?.id;
        created = true;
      }

      const promptResponse = await ctx.api.prompt(sessionId, prompt);
      const after = promptResponse?.data?.time?.created ?? Date.now();

      const wait = await waitForTurn(ctx.api, sessionId, after, timeoutMs);
      const turn = collectTurn(wait.messages, after);

      let status = "completed";
      if (wait.kind === "permission") status = "permission_required";
      else if (wait.kind === "timeout") status = "timeout";
      else if (turn.outcome === "failed") status = "failed";
      else if (turn.outcome === "interrupted") status = "interrupted";

      return textResult({
        status,
        session_id: sessionId,
        created_session: created,
        directory: workingDirectory,
        ...turn,
        pending_permissions:
          wait.kind === "permission" ? wait.permissions.map(pendingPermissionSummary) : undefined,
        hint:
          wait.kind === "permission"
            ? "OpenCode is waiting for approval. Call opencode_reply_permission, then opencode_wait."
            : wait.kind === "timeout"
              ? "The agent is still running. Call opencode_wait with this session_id, or opencode_interrupt to stop it."
              : undefined,
      });
    }),
  );

  server.registerTool(
    "opencode_wait",
    {
      title: "Wait for OpenCode",
      description:
        "Wait for the current turn of an existing session to finish and return its result. Use this after a timeout, after replying to a permission request, or to check long-running work.",
      inputSchema: {
        session_id: z.string().describe("OpenCode session ID."),
        timeout_seconds: z.number().optional().describe("Maximum time to wait (default 45, max 900)."),
      },
    },
    guard(async ({ session_id, timeout_seconds }) => {
      const timeoutMs = timeoutArg(timeout_seconds, ctx.config.promptTimeoutMs);
      const recent = await ctx.api.messages(session_id, { limit: 100, order: "desc" });
      const messages = recent?.data ?? [];
      const lastUser = messages.find((message) => message.type === "user");
      const { session, directory } = await loadSessionDirectory(ctx, session_id);
      const after = lastUser?.time?.created ?? session?.time?.created ?? 0;

      const wait = await waitForTurn(ctx.api, session_id, after, timeoutMs);
      const turn = collectTurn(wait.messages, after);
      let status = "completed";
      if (wait.kind === "permission") status = "permission_required";
      else if (wait.kind === "timeout") status = "timeout";
      else if (turn.outcome === "failed") status = "failed";
      else if (turn.outcome === "interrupted") status = "interrupted";

      return textResult({
        status,
        session_id,
        directory,
        ...turn,
        pending_permissions:
          wait.kind === "permission" ? wait.permissions.map(pendingPermissionSummary) : undefined,
        hint:
          wait.kind === "permission"
            ? "OpenCode is waiting for approval. Call opencode_reply_permission, then opencode_wait."
            : wait.kind === "timeout"
              ? "Still running. Call opencode_wait again or opencode_interrupt."
              : undefined,
      });
    }),
  );

  server.registerTool(
    "opencode_messages",
    {
      title: "Read session transcript",
      description:
        "Read recent messages of an OpenCode session, including user prompts, assistant text, tool calls, shell commands, and errors. Useful to understand what happened during a long turn.",
      inputSchema: {
        session_id: z.string().describe("OpenCode session ID."),
        limit: z.number().int().min(1).max(100).optional().describe("Number of messages (default 20)."),
        order: z.enum(["asc", "desc"]).optional().describe("Newest first (desc) or oldest first (asc). Default desc."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ session_id, limit, order }) => {
      await loadSessionDirectory(ctx, session_id);
      const response = await ctx.api.messages(session_id, {
        limit: limit ?? 20,
        order: order ?? "desc",
      });
      const messages = (response?.data ?? []).map(summarizeMessage);
      return textResult({
        session_id,
        messages: order === "asc" ? messages : messages.reverse(),
        next_cursor: response?.cursor?.next ?? undefined,
      });
    }),
  );

  server.registerTool(
    "opencode_diff",
    {
      title: "Show OpenCode changes",
      description:
        "Return the unified diff of files changed by a session, optionally for a specific range of user turns. Use this to review or verify edits before reporting back to the user.",
      inputSchema: {
        session_id: z.string().describe("OpenCode session ID."),
        from: z.string().optional().describe("Message ID of the user turn to diff from (default: latest turn)."),
        to: z.string().optional().describe("Message ID of the user turn that ends the range."),
        context: z.number().int().min(0).max(20).optional().describe("Unchanged lines around each hunk."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ session_id, from, to, context }) => {
      await loadSessionDirectory(ctx, session_id);
      const response = await ctx.api.diff(session_id, {
        from,
        to,
        context: context === undefined ? undefined : String(context),
      });
      const files = response?.data ?? [];
      let budget = 80_000;
      const summarized = files.map((file) => {
        const patch = file.patch ?? "";
        const allowed = Math.max(0, Math.min(patch.length, budget));
        budget -= allowed;
        return {
          file: file.file,
          status: file.status,
          additions: file.additions,
          deletions: file.deletions,
          patch: allowed === patch.length ? patch : `${patch.slice(0, allowed)}\n… [patch truncated]`,
        };
      });
      return textResult({
        session_id,
        files: summarized,
        total_additions: files.reduce((sum, file) => sum + (file.additions ?? 0), 0),
        total_deletions: files.reduce((sum, file) => sum + (file.deletions ?? 0), 0),
        truncated: budget <= 0,
        hint: files.length
          ? undefined
          : "No file changes were recorded for this turn. OpenCode tracks diffs through git/snapshots; make sure the workspace is a git repository and the agent actually edited files.",
      });
    }),
  );

  server.registerTool(
    "opencode_reply_permission",
    {
      title: "Answer a permission request",
      description:
        "Approve or reject a pending OpenCode permission request. After replying, call opencode_wait to collect the rest of the turn.",
      inputSchema: {
        session_id: z.string().describe("OpenCode session ID."),
        request_id: z.string().describe("The request_id from pending_permissions."),
        decision: z.enum(["once", "always", "reject"]).describe("Allow once, always allow this action, or reject."),
        message: z.string().optional().describe("Optional note shown to the agent when rejecting."),
      },
    },
    guard(async ({ session_id, request_id, decision, message }) => {
      await ctx.api.replyPermission(session_id, request_id, decision, message);
      return textResult({
        session_id,
        request_id,
        decision,
        hint: decision === "reject" ? undefined : "Call opencode_wait to collect the rest of the turn.",
      });
    }),
  );

  server.registerTool(
    "opencode_interrupt",
    {
      title: "Stop OpenCode",
      description:
        "Interrupt the agent loop for a session. Use when a task is stuck or the user asks to stop.",
      inputSchema: {
        session_id: z.string().describe("OpenCode session ID."),
      },
    },
    guard(async ({ session_id }) => {
      await ctx.api.interrupt(session_id);
      return textResult({ session_id, interrupted: true });
    }),
  );

  server.registerTool(
    "opencode_read_file",
    {
      title: "Read a file",
      description:
        "Read a file from the workspace through OpenCode. Paths are relative to the directory (or absolute). Prefer this over guessing file contents. Does not invoke any AI model.",
      inputSchema: {
        path: z.string().min(1).describe("File path, relative to directory or absolute."),
        directory: z.string().optional().describe("Absolute workspace directory (defaults to the bridge directory)."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ path, directory }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      const target = await resolveTargetPath(ctx, workingDirectory, path);
      const buffer = await ctx.api.readFile(workingDirectory, target);
      const binary = buffer.includes(0);
      if (binary) {
        return textResult({
          path: target,
          directory: workingDirectory,
          binary: true,
          size: buffer.length,
          base64: buffer.length <= 32_000 ? buffer.toString("base64") : undefined,
          hint: buffer.length > 32_000 ? "File too large to inline as base64." : undefined,
        });
      }
      const text = buffer.toString("utf8");
      return textResult({
        path: target,
        directory: workingDirectory,
        size: buffer.length,
        text: truncate(text, 120_000),
      });
    }),
  );

  server.registerTool(
    "opencode_write_file",
    {
      title: "Write a file",
      description:
        "Write a full UTF-8 file through OpenCode, creating parent directories. For existing files prefer workspace_edit (exact replacement, returns a diff); use this to create new files or replace their entire contents. Does not invoke any AI model.",
      inputSchema: {
        path: z.string().min(1).describe("File path, relative to directory or absolute."),
        content: z.string().describe("Full new file contents."),
        directory: z.string().optional().describe("Absolute workspace directory (defaults to the bridge directory)."),
      },
    },
    guard(async ({ path, content, directory }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      const target = await resolveTargetPath(ctx, workingDirectory, path);
      const response = await ctx.api.writeFile(workingDirectory, target, content);
      return textResult({
        path: response?.data?.path ?? target,
        directory: workingDirectory,
        bytes: Buffer.byteLength(content, "utf8"),
      });
    }),
  );

  server.registerTool(
    "workspace_list",
    {
      title: "List workspace directory",
      description:
        "List files and directories in the workspace through OpenCode, without invoking any AI model. Use this to explore the repo before editing.",
      inputSchema: {
        path: z.string().optional().describe('Directory to list, relative to the workspace or absolute. Defaults to the workspace root.'),
        directory: z.string().optional().describe("Absolute workspace directory (defaults to the bridge directory)."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ path, directory }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      const response = await ctx.api.listDir(workingDirectory, path);
      const entries = (response?.data ?? [])
        .map((entry) => ({ path: entry.path, type: entry.type }))
        .sort((a, b) =>
          a.type === b.type ? a.path.localeCompare(b.path) : a.type === "directory" ? -1 : 1,
        );
      return textResult({
        directory: workingDirectory,
        path: path ?? ".",
        entries: entries.slice(0, 500),
        count: entries.length,
        truncated: entries.length > 500,
      });
    }),
  );

  server.registerTool(
    "workspace_find",
    {
      title: "Find files in the workspace",
      description:
        "Search for files or directories by path/name in the workspace, without invoking any AI model. Returns matching relative paths.",
      inputSchema: {
        query: z.string().min(1).describe("Text to match against file paths."),
        type: z.enum(["file", "directory"]).optional().describe("Restrict results to files or directories."),
        limit: z.number().int().min(1).max(200).optional().describe("Maximum results (default 50)."),
        directory: z.string().optional().describe("Absolute workspace directory (defaults to the bridge directory)."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ query, type, limit, directory }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      const response = await ctx.api.findFiles(workingDirectory, query, {
        type,
        limit: limit ?? 50,
      });
      return textResult({
        directory: workingDirectory,
        query,
        entries: (response?.data ?? []).map((entry) => ({ path: entry.path, type: entry.type })),
      });
    }),
  );

  server.registerTool(
    "workspace_edit",
    {
      title: "Edit a file with exact replacement",
      description:
        "Replace an exact string in a file. This is the fastest way for you to make targeted edits yourself: no OpenCode model is invoked. Read the file first and include enough surrounding context for old_string to be unique, or set replace_all. Returns a unified diff of the change.",
      inputSchema: {
        path: z.string().min(1).describe("File path, relative to the workspace or absolute."),
        old_string: z.string().min(1).describe("Exact text to replace, including whitespace."),
        new_string: z.string().describe("Replacement text. Use an empty string to delete."),
        replace_all: z.boolean().optional().describe("Replace every occurrence instead of requiring a unique match."),
        directory: z.string().optional().describe("Absolute workspace directory (defaults to the bridge directory)."),
      },
    },
    guard(async ({ path, old_string, new_string, replace_all, directory }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      const target = await resolveTargetPath(ctx, workingDirectory, path);
      const buffer = await ctx.api.readFile(workingDirectory, target);
      if (buffer.includes(0)) {
        throw new Error(`${path} looks like a binary file; workspace_edit only supports text files.`);
      }
      const oldText = buffer.toString("utf8");
      if (old_string === new_string) {
        return textResult({ path, directory: workingDirectory, changed: false, hint: "old_string and new_string are identical." });
      }

      const occurrences = oldText.split(old_string).length - 1;
      if (occurrences === 0) {
        throw new Error(
          `old_string was not found in ${path}. It must match exactly, including indentation and line endings. Read the file again with opencode_read_file.`,
        );
      }
      if (occurrences > 1 && !replace_all) {
        throw new Error(
          `old_string matches ${occurrences} times in ${path}. Add more surrounding context or set replace_all: true.`,
        );
      }

      const newText = oldText.split(old_string).join(new_string);
      await ctx.api.writeFile(workingDirectory, target, newText);

      const patch = createTwoFilesPatch(path, path, oldText, newText, "before", "after", {
        context: 3,
      });

      return textResult({
        path: target,
        directory: workingDirectory,
        changed: true,
        replacements: replace_all ? occurrences : 1,
        bytes: Buffer.byteLength(newText, "utf8"),
        patch: truncate(patch, 30_000),
      });
    }),
  );

  server.registerTool(
    "workspace_apply_patch",
    {
      title: "Apply a unified patch",
      description:
        "Apply a unified diff to the workspace with `git apply` (works outside git repositories too). Use this to make multi-file or multi-hunk edits yourself without invoking OpenCode's model. The patch is applied from the workspace root.",
      inputSchema: {
        patch: z.string().min(1).describe("Unified diff text (as produced by git diff or workspace_edit)."),
        directory: z.string().optional().describe("Absolute workspace directory (defaults to the bridge directory)."),
        timeout_seconds: z.number().optional().describe("Maximum time to wait (default 60, max 300)."),
      },
    },
    guard(async ({ patch, directory, timeout_seconds }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      if (Buffer.byteLength(patch, "utf8") > 512 * 1024) {
        throw new Error("Patch is larger than 512 KB; split it into smaller patches.");
      }
      const timeoutMs = timeoutArg(timeout_seconds, 60_000, { maxSeconds: 300 });
      const scratch = await mkdtemp(join(tmpdir(), "mcptunnel-patch-"));
      const patchFile = join(scratch, "change.patch");
      try {
        await writeFile(patchFile, patch, "utf8");
        const root = await findGitRoot(workingDirectory);
        const prefix = root ? relative(root, workingDirectory).split(sep).join("/") : "";
        const directoryArg = prefix ? ` --directory="${prefix}"` : "";
        const command = `git -C "${root ?? workingDirectory}" apply --recount --whitespace=nowarn${directoryArg} "${patchFile}"`;
        const result = await runLocationShell(ctx.api, workingDirectory, command, {
          timeoutMs,
        });
        if (result.exit !== 0 || result.timedOut) {
          throw new Error(
            `git apply failed (status ${result.status}, exit ${result.exit ?? "?"}).\n${truncate(result.output, 8_000)}`,
          );
        }
        return textResult({
          applied: true,
          directory: workingDirectory,
          exit: result.exit,
          output: truncate(result.output, 8_000),
          hint: "Call workspace_git_status or workspace_git_diff to review the result.",
        });
      } finally {
        await rm(scratch, { recursive: true, force: true }).catch(() => {});
      }
    }),
  );

  server.registerTool(
    "workspace_git_status",
    {
      title: "Workspace git status",
      description:
        "Show the current git branch and changed files in the workspace (staged and unstaged), without invoking any AI model.",
      inputSchema: {
        directory: z.string().optional().describe("Absolute workspace directory (defaults to the bridge directory)."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ directory }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      try {
        const infoData = await gitInfo(ctx, workingDirectory);
        const status = await ctx.api.vcsStatus(workingDirectory);
        const files = (status?.data ?? []).sort((a, b) => a.file.localeCompare(b.file));
        const provider = infoData?.provider;
        const branch = infoData?.branch?.current;
        if (!provider && !branch) {
          return textResult({
            directory: workingDirectory,
            git: false,
            hint: "This workspace is not a git repository. Use opencode_shell for other commands.",
          });
        }
        return textResult({
          directory: workingDirectory,
          git: true,
          provider,
          branch,
          default_branch: infoData?.branch?.default,
          files: files.slice(0, 500),
          count: files.length,
          total_additions: files.reduce((sum, file) => sum + (file.additions ?? 0), 0),
          total_deletions: files.reduce((sum, file) => sum + (file.deletions ?? 0), 0),
        });
      } catch (error) {
        return textResult({
          directory: workingDirectory,
          git: false,
          error: error.message,
          hint: "This workspace may not be a git repository. Use workspace_shell/opencode_shell for other commands.",
        });
      }
    }),
  );

  server.registerTool(
    "workspace_git_diff",
    {
      title: "Workspace git diff",
      description:
        "Return the workspace diff (uncommitted changes by default) as unified patches, without invoking any AI model. Use this to review your own edits before reporting back.",
      inputSchema: {
        mode: z.enum(["working", "branch", "committed"]).optional().describe("Diff mode (default working = uncommitted changes)."),
        base: z.string().optional().describe("Base ref for branch/committed modes."),
        context: z.number().int().min(0).max(20).optional().describe("Unchanged lines around each hunk (default 3)."),
        include_untracked: z.boolean().optional().describe("Include untracked files (default true)."),
        directory: z.string().optional().describe("Absolute workspace directory (defaults to the bridge directory)."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ mode, base, context, include_untracked, directory }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      try {
        const infoData = await gitInfo(ctx, workingDirectory);
        if (!infoData?.provider && !infoData?.branch?.current) {
          return textResult({
            directory: workingDirectory,
            git: false,
            hint: "This workspace is not a git repository.",
          });
        }
        const response = await ctx.api.vcsDiff(workingDirectory, {
          mode: mode ?? "working",
          base,
          context: String(context ?? 3),
          untracked: include_untracked === false ? undefined : "files",
        });
        const files = response?.data ?? [];
        let budget = 80_000;
        const summarized = files.map((file) => {
          const patch = file.patch ?? "";
          const allowed = Math.max(0, Math.min(patch.length, budget));
          budget -= allowed;
          return {
            file: file.file,
            status: file.status,
            additions: file.additions,
            deletions: file.deletions,
            patch: allowed === patch.length ? patch : `${patch.slice(0, allowed)}\n… [patch truncated]`,
          };
        });
        return textResult({
          directory: workingDirectory,
          mode: mode ?? "working",
          files: summarized,
          total_additions: files.reduce((sum, file) => sum + (file.additions ?? 0), 0),
          total_deletions: files.reduce((sum, file) => sum + (file.deletions ?? 0), 0),
          truncated: budget <= 0,
          hint: files.length ? undefined : "No uncommitted changes.",
        });
      } catch (error) {
        return textResult({
          directory: workingDirectory,
          git: false,
          error: error.message,
          hint: "This workspace may not be a git repository.",
        });
      }
    }),
  );

  server.registerTool(
    "workspace_process_start",
    {
      title: "Start a background process",
      description:
        "Start a long-running command in the background (Metro, Expo, npm run dev, test watch mode) and return its process id plus initial output. Use opencode_shell for one-shot commands; use this when the command does not exit on its own.",
      inputSchema: {
        command: z.string().min(1).describe("Command to run, e.g. \"npm run start\"."),
        directory: z.string().optional().describe("Absolute working directory (defaults to the bridge directory)."),
        name: z.string().optional().describe("Short label for the process, e.g. \"Metro\"."),
        wait_seconds: z.number().optional().describe("How long to collect startup output before returning (default 2, max 10)."),
      },
    },
    guard(async ({ command, directory, name, wait_seconds }) => {
      const workingDirectory = await resolveDirectory(ctx, directory);
      const waitMs = Math.max(0, Math.min(Number(wait_seconds ?? 2), 10)) * 1_000;
      const result = await startProcess({ command, directory: workingDirectory, name, waitMs });
      return textResult({
        ...result,
        directory: workingDirectory,
        hint:
          result.still_running
            ? "Use workspace_process_logs with wait_for to wait for a readiness line, and workspace_process_stop when done."
            : "The process exited. Read the output above; for short commands prefer opencode_shell.",
      });
    }),
  );

  server.registerTool(
    "workspace_process_logs",
    {
      title: "Read background process output",
      description:
        "Read the tail of a background process log. Optionally wait until the output contains a string (for example a dev server's ready line). Use this instead of asking the user to copy terminal output.",
      inputSchema: {
        process_id: z.string().describe("Process id returned by workspace_process_start."),
        max_bytes: z.number().optional().describe("Maximum output bytes to return (default 20000, max 200000)."),
        wait_for: z.string().optional().describe("Wait until the log contains this text (for example \"Metro waiting\")."),
        timeout_seconds: z.number().optional().describe("Maximum wait time when wait_for is set (default 15, max 120)."),
      },
      annotations: { readOnlyHint: true },
    },
    guard(async ({ process_id, max_bytes, wait_for, timeout_seconds }) => {
      const maxBytes = Math.max(1_000, Math.min(Number(max_bytes ?? 20_000), 200_000));
      const result = wait_for
        ? await waitForOutput(process_id, {
            needle: wait_for,
            timeoutMs: Math.max(0, Math.min(Number(timeout_seconds ?? 15), 120)) * 1_000,
          })
        : await readProcess(process_id, { maxBytes });
      return textResult({
        ...result,
        output: result.output.slice(-maxBytes),
        hint: result.timed_out
          ? "Still running without the requested text. Call workspace_process_logs again or stop it."
          : undefined,
      });
    }),
  );

  server.registerTool(
    "workspace_process_list",
    {
      title: "List background processes",
      description:
        "List background processes started through the bridge, with status, exit code, and log file path.",
      inputSchema: {},
      annotations: { readOnlyHint: true },
    },
    guard(async () => {
      const entries = await listProcesses();
      return textResult({ count: entries.length, processes: entries });
    }),
  );

  server.registerTool(
    "workspace_process_stop",
    {
      title: "Stop a background process",
      description:
        "Stop a background process (and its child processes) started with workspace_process_start. Returns the final output and exit information.",
      inputSchema: {
        process_id: z.string().describe("Process id returned by workspace_process_start."),
        force: z.boolean().optional().describe("Send SIGKILL immediately instead of SIGTERM."),
        timeout_seconds: z.number().optional().describe("How long to wait for exit (default 5, max 30)."),
      },
    },
    guard(async ({ process_id, force, timeout_seconds }) => {
      const timeoutMs = Math.max(0, Math.min(Number(timeout_seconds ?? 5), 30)) * 1_000;
      const result = await stopProcess(process_id, { force, timeoutMs });
      return textResult({
        ...result,
        output: result.output.slice(-40_000),
        hint: result.status === "running" ? "Still running; retry with force: true." : undefined,
      });
    }),
  );

  server.registerTool(
    "opencode_shell",
    {
      title: "Run a shell command",
      description:
        "Run one shell command in a session's working directory through OpenCode and return its merged output and exit code. Creates a session if session_id is omitted. Waits up to the given timeout.",
      inputSchema: {
        command: z.string().min(1).describe("Shell command to execute."),
        session_id: z.string().optional().describe("Existing session whose directory should be used."),
        directory: z.string().optional().describe("Absolute working directory for a new session."),
        timeout_seconds: z.number().optional().describe("Maximum time to wait (default 45, max 600)."),
      },
    },
    guard(async ({ command, session_id, directory, timeout_seconds }) => {
      const timeoutMs = timeoutArg(timeout_seconds, 45_000, { maxSeconds: 600 });
      let sessionId = session_id?.trim();
      let workingDirectory;

      if (sessionId) {
        const loaded = await loadSessionDirectory(ctx, sessionId);
        workingDirectory = loaded.directory;
      } else {
        workingDirectory = await resolveDirectory(ctx, directory);
        const created = await ctx.api.createSession({
          directory: workingDirectory,
          title: `ChatGPT shell: ${command.slice(0, 50)}`,
        });
        sessionId = created?.data?.id;
      }

      const startedAt = Date.now();
      await ctx.api.runShell(sessionId, command);

      const deadline = startedAt + timeoutMs;
      let shellMessage;
      while (Date.now() < deadline) {
        const response = await ctx.api.messages(sessionId, { limit: 20, order: "desc" });
        shellMessage = (response?.data ?? []).find(
          (message) =>
            message.type === "shell" &&
            message.command === command &&
            message.time?.created >= startedAt,
        );
        if (shellMessage && shellMessage.status !== "running") break;
        await new Promise((resolvePromise) => setTimeout(resolvePromise, 500));
      }

      return textResult({
        session_id: sessionId,
        directory: workingDirectory,
        command,
        status: shellMessage?.status ?? "running",
        exit: shellMessage?.exit,
        output: truncate(shellMessage?.output?.output ?? "", 40_000),
        timed_out: !shellMessage || shellMessage.status === "running" ? true : undefined,
      });
    }),
  );
}

export function instructions(ctx) {
  return [
    "You are connected to a local workspace and OpenCode coding agent on the user's Mac through MCP Tunnel.",
    `The default workspace is ${ctx.config.defaultDirectory}. Allowed workspace roots: ${(ctx.config.allowedDirectories ?? []).join(", ")}; directories outside these roots are rejected.`,
    "You can be the editor yourself with tools that do not invoke any AI model: workspace_list, workspace_find, opencode_read_file, workspace_edit, workspace_apply_patch, workspace_git_status, workspace_git_diff, and opencode_shell. Prefer workspace_edit for targeted changes and workspace_apply_patch for multi-file edits.",
    "For long-running commands such as Metro/dev servers or watch modes, use workspace_process_start and then workspace_process_logs (optionally with wait_for) to read output; stop them with workspace_process_stop. Use opencode_shell only for commands that exit.",
    "Alternatively, delegate a multi-step coding task to OpenCode's own model with opencode_prompt; OpenCode edits files, runs commands, and returns a summary. Reuse the returned session_id for follow-ups in the same task.",
    "After either kind of edit, call workspace_git_diff or opencode_diff to review exactly what changed.",
    "If an opencode_prompt result has status permission_required, show the request, call opencode_reply_permission, then opencode_wait.",
    "If a result has status timeout, call opencode_wait again instead of resending the prompt.",
    "Call opencode_status first if you need valid model IDs or agent IDs.",
  ].join(" ");
}

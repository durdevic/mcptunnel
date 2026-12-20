# OpenCode MCP bridge

Expose a local [OpenCode](https://opencode.ai) coding agent as an MCP server, so ChatGPT (through **MCP Tunnel**) can send coding tasks to OpenCode and review the result.

```
ChatGPT  ──MCP Tunnel──▶  opencode-bridge  ──HTTP──▶  opencode serve
 (cloud)                   (this folder)              (local agent)
                                                          │
                                                          ├─ reads/edits files
                                                          ├─ runs commands/tests
                                                          └─ reports a diff
```

The bridge is intentionally a thin adapter: OpenCode does the actual work (edits, shell, tests, permissions), and the bridge exposes that work as a handful of MCP tools. Nothing is exposed outside `127.0.0.1`.

## Requirements

- macOS (or any machine where OpenCode runs)
- Node.js 20.6+
- OpenCode CLI installed (`opencode --version`) with a working model configured
- An MCP Tunnel setup that supports custom MCP plugins with **write** access

> The bridge starts `opencode serve` itself and reads the one-time server password from its output. You do **not** need to run a server manually.

## Quick start

```bash
cd tools/opencode-bridge
npm install

# Use a model that actually works in your region. Check IDs with:
#   opencode models   (or call the opencode_status tool later)
OPENCODE_DEFAULT_DIRECTORY="$HOME/Documents/Projects/my-repo" \
OPENCODE_MODEL="deepseek/deepseek-flash" \
npm start
```

Or copy `.env.example` to `.env` and run `npm run start:env`.

> **Quote values that contain spaces.** `service.sh` loads `.env` with bash, so an
> unquoted path such as `OPENCODE_DEFAULT_DIRECTORY=/Users/you/My Repo` runs
> `Repo` as a command and `./service.sh install` fails with `command not found`.
> Quoted values are read correctly by both bash and `node --env-file`.
>
> **Running a second bridge?** Give it its own `OPENCODE_BRIDGE_PORT` (e.g. `19505`)
> **and** its own `OPENCODE_PORT` (e.g. `4098`), plus a separate LaunchAgent label —
> `service.sh` manages one instance.

You should see:

```
[opencode-bridge] started opencode serve on http://127.0.0.1:4097 (version ...)
[opencode-bridge] listening on http://127.0.0.1:19503/mcp
[opencode-bridge] workspace: /Users/you/Documents/Projects/my-repo
```

Sanity check:

```bash
curl -s http://127.0.0.1:19503/healthz
```

## Folders from the MCP Tunnel app

The macOS app can manage this bridge's allowed folders. It writes:

```
~/Library/Application Support/MCPTunnel/opencode-bridge.json
```

```json
{ "allowedDirectories": ["/Users/you/Documents/Projects/my-repo"] }
```

The bridge reads it at startup and **watches it**, so folder changes apply without a restart. When this file exists it takes precedence over `OPENCODE_ALLOWED_DIRECTORIES`. An empty list means "only `OPENCODE_DEFAULT_DIRECTORY`". Deleting the file falls back to the environment variable.

Set a different path with `OPENCODE_BRIDGE_CONFIG` if the bridge and app are on different machines.

## Run at login (recommended)

`service.sh` installs a per-user macOS LaunchAgent so the bridge starts at login and restarts if it crashes.

```bash
cd tools/opencode-bridge
cp .env.example .env     # then edit the workspace and model
./service.sh install

./service.sh status      # launchd state + health JSON
./service.sh logs        # follow stderr
./service.sh restart     # after editing .env
./service.sh uninstall
```

The LaunchAgent finds Node.js 20.6 or newer each time it starts. For an nvm
installation, it tries the default alias, then the newest installed Node if the
default is unavailable. Run `./service.sh restart` once after updating from an
older checkout to migrate an existing LaunchAgent. Future Node upgrades use the
same restart command.

Logs are in `~/Library/Logs/opencode-bridge/`. Restart the service after changing
`.env` so Node reads the updated file.

## Connect it to MCP Tunnel

1. Open **MCP Tunnel** → **App Profiles & Variables** → **+** (new profile).
2. Set **MCP Server URL** to `http://127.0.0.1:19503/mcp`.
3. If you set `OPENCODE_BRIDGE_TOKEN`, paste the same value into **Target MCP Bearer Token**.
4. Save the profile and start the tunnel.
5. In ChatGPT → **Plugins** → **Add custom MCP server** → select your tunnel, then enable the plugin in a chat.
6. Ask ChatGPT to call `opencode_status`, then `opencode_prompt` with a task.

A typical conversation:

> **You:** Add a `--verbose` flag to the CLI parser, then run the tests.
>
> ChatGPT calls `opencode_prompt` → OpenCode edits files and runs tests.
> ChatGPT calls `opencode_diff` → sees the exact patch.
> ChatGPT replies with the summary and test results.

## Tools

| Tool | Purpose |
| --- | --- |
| `opencode_status` | Server version, agents, enabled models, workspace, running sessions. Call this first. |
| `opencode_list_sessions` | Find a session by title or directory to continue earlier work. |
| `opencode_prompt` | Create/reuse a session, send a task, wait for the turn, return reply + tool calls + outcome. |
| `opencode_wait` | Poll a long-running turn (after a timeout or a permission reply). |
| `opencode_messages` | Read the transcript: user prompts, assistant text, tool calls, shell output, errors. |
| `opencode_diff` | Unified patch of files changed by the session/turn. |
| `opencode_reply_permission` | Approve/reject a pending `edit`/`bash`/etc. request. |
| `opencode_interrupt` | Stop a stuck turn. |
| `opencode_read_file` / `opencode_write_file` | Full file read/write through OpenCode (no model call). |
| `opencode_shell` | Run one command in a session's directory and return output/exit code. |
| `workspace_list` / `workspace_find` | Explore the workspace without a model call. |
| `workspace_edit` | Exact-string replacement with uniqueness check; returns a unified diff. |
| `workspace_apply_patch` | Apply a unified diff with `git apply` (multi-file edits). |
| `workspace_git_status` / `workspace_git_diff` | Branch, changed files, and uncommitted patches. |
| `workspace_process_start` | Start a long-running command (Metro, dev server, watch mode) in the background. |
| `workspace_process_logs` | Tail its output, or wait until a readiness line appears. |
| `workspace_process_list` | List background processes and their status. |
| `workspace_process_stop` | Stop a process and its children, returning final output. |

### Long-running processes

Dev servers and watch modes should not run through `opencode_shell` because it waits for the command to exit. Use the process tools instead:

1. `workspace_process_start` with `{ "command": "npm run start", "directory": ".../my-rn-app", "name": "Metro" }`
2. `workspace_process_logs` with `{ "process_id": "proc_...", "wait_for": "Metro waiting" }`
3. Read more with `workspace_process_logs`, then `workspace_process_stop` when done.

Output is written to a log file (`/tmp/opencode-bridge/processes/<id>.log` on macOS) so it is not lost between calls. Processes are stopped when the bridge shuts down.

### Edit directly vs. delegate

Two modes are available:

- **You edit (no OpenCode model):** `workspace_*` tools plus `opencode_read_file` / `opencode_write_file` / `opencode_shell`. ChatGPT does the reasoning and writes the change; OpenCode is only the file/command backend. Workspaces are limited to `OPENCODE_ALLOWED_DIRECTORIES`.
- **OpenCode edits:** `opencode_prompt` hands the task to OpenCode's configured model. Useful for multi-step work (edit + tests + fix), but consumes that model's tokens.

Both modes can be mixed in one task.

`opencode_prompt` returns `status` values: `completed`, `failed`, `interrupted`, `permission_required`, `timeout`.

## Windows and Linux

The menu bar app is macOS-only (Swift/AppKit). The bridge itself is plain Node and runs on Windows and Linux when started manually:

1. Install Node 20.6+ and OpenCode. On Windows, use the standalone OpenCode binary (OpenCode does not support Windows package managers) and put it on `PATH`, or set `OPENCODE_BIN`.
2. `cd tools/opencode-bridge && npm install`, then copy `.env.example` to `.env`.
   - `OPENCODE_ALLOWED_DIRECTORIES` uses `;` on Windows and `:` on macOS/Linux.
3. Run `npm start` (or supervise it with Task Scheduler/NSSM on Windows, systemd on Linux).
4. Run the OpenAI [tunnel-client](https://github.com/openai/tunnel-client/releases) for your platform (Windows and Linux builds are published) with `MCP_SERVER_URL=http://127.0.0.1:19503/mcp`, plus `CONTROL_PLANE_TUNNEL_ID`, `CONTROL_PLANE_API_KEY`, and a health port.
5. There is no app folder picker outside macOS. Edit `.env`, or write the app-managed config file directly:
   - Windows: `%APPDATA%\MCPTunnel\opencode-bridge.json`
   - Linux: `~/.config/mcptunnel/opencode-bridge.json`

`service.sh` is macOS-only. `workspace_apply_patch` works cross-platform through `git apply`; `opencode_shell` uses the shell configured in OpenCode for the platform.

## Configuration

All variables are optional except that a usable model must exist on the OpenCode side.

| Variable | Default | Meaning |
| --- | --- | --- |
| `OPENCODE_DEFAULT_DIRECTORY` | current directory | Default workspace for new sessions. |
| `OPENCODE_ALLOWED_DIRECTORIES` | default directory | Absolute roots the bridge may touch, separated by `:` on macOS/Linux and `;` on Windows. Directories outside these are rejected. Used when the app-managed file below is absent. |
| `OPENCODE_MODEL` | OpenCode default | Default model, `providerID/modelID`. **Set this if OpenCode's default is region-blocked.** |
| `OPENCODE_AGENT` | OpenCode default | Default agent (`build`, `plan`, …). |
| `OPENCODE_BRIDGE_PORT` | `19503` | Port for the MCP endpoint. |
| `OPENCODE_BRIDGE_HOST` | `127.0.0.1` | Bind address. Keep it on loopback. |
| `OPENCODE_BRIDGE_TOKEN` | none | Require `Authorization: Bearer <token>` on `/mcp`. |
| `OPENCODE_BRIDGE_STATELESS` | `0` | Set to `1` if a client cannot keep `mcp-session-id`. |
| `OPENCODE_BRIDGE_SESSION_TTL_MS` | `1800000` | Close MCP sessions idle longer than this (30 minutes). |
| `OPENCODE_BRIDGE_SESSION_SWEEP_MS` | `60000` | How often to check for idle/excess MCP sessions. |
| `OPENCODE_BRIDGE_MAX_SESSIONS` | `200` | Hard cap on open MCP sessions; oldest are closed first. |
| `OPENCODE_BRIDGE_DEBUG` | `0` | Log OpenCode HTTP calls (no file contents or secrets). |
| `OPENCODE_PROMPT_TIMEOUT_MS` | `45000` | Default wait for a turn. Kept under typical MCP client timeouts; longer work continues in OpenCode. |
| `OPENCODE_PORT` | `4097` | Port used when the bridge spawns `opencode serve`. |
| `OPENCODE_SERVER_URL` | none | Reuse an already-running server instead of spawning one. |
| `OPENCODE_SERVER_PASSWORD` | none | Password printed by `opencode serve` (required with `OPENCODE_SERVER_URL`). |
| `OPENCODE_BIN` | `opencode` | Path to the OpenCode CLI. |

### Reuse an existing server

```bash
opencode serve --port 4097
# server password is printed once

OPENCODE_SERVER_URL=http://127.0.0.1:4097 \
OPENCODE_SERVER_PASSWORD='...' \
OPENCODE_DEFAULT_DIRECTORY="$PWD" \
npm start
```

## How waiting and permissions work

MCP tool calls block while OpenCode works. The bridge polls the session every 1.5 s and returns as soon as:

- the turn becomes idle → reply, tool calls, outcome, cost;
- a permission request appears → `status: "permission_required"` with `request_id`s;
- the timeout is hit → `status: "timeout"`; the turn keeps running, so call `opencode_wait`.

Permission prompts never hang the tunnel: ChatGPT gets the request, asks you, calls `opencode_reply_permission`, then `opencode_wait`.

## Security

This bridge lets a cloud model edit files and run commands as your user. Treat it like giving someone a terminal.

- Keep the bridge on `127.0.0.1` and only reachable through your OpenAI tunnel.
- Keep `OPENCODE_ALLOWED_DIRECTORIES` narrow (e.g. `~/Documents/Projects`, never `$HOME` or `/`). Every tool, file path, and session outside those roots is rejected, including absolute paths and `../` escapes.
- The allowlist is a guardrail, not a sandbox: `opencode_shell` and `workspace_process_start` run real commands as your user and can still reach anything your account can. Deny or gate `bash` in OpenCode's `permissions` if you need a hard boundary.
- Point `OPENCODE_DEFAULT_DIRECTORY` at a single repository, not your home directory.
- Use OpenCode's `permissions` config (`opencode.json`) to make `edit`/`bash` require approval, or to deny actions you never want.
- Set `OPENCODE_BRIDGE_TOKEN` and configure the same token in MCP Tunnel if you want a second gate.
- Never expose the bridge port through a public URL or port forward.
- Review `opencode_diff` before accepting large changes.

## Troubleshooting

**`This model is not available in your country` / `provider.auth`**
OpenCode's default model is region-restricted. Set `OPENCODE_MODEL` to a provider/model that works for you, e.g. `OPENCODE_MODEL=deepseek/deepseek-flash`. `opencode_status` lists enabled models after the bridge is running.

**`port 4097 is already in use`**
Another OpenCode server is running. Either reuse it (`OPENCODE_SERVER_URL` + `OPENCODE_SERVER_PASSWORD`) or set `OPENCODE_PORT` to a free port.

**`port 19503 is already in use`**
Another bridge instance is running. Set `OPENCODE_BRIDGE_PORT`.

**MCP shows 406 / "Not Acceptable"**
MCP Streamable HTTP clients must send `Accept: application/json, text/event-stream`. Real MCP clients and the tunnel do this automatically; hand-written curl tests need it.

**`opencode_status` returns no agents**
The bridge loads the location's config before listing agents. If this still happens, verify `OPENCODE_DEFAULT_DIRECTORY` is a real directory and that OpenCode starts normally there.

**`opencode_diff` is empty**
OpenCode records diffs through git/snapshots. Run the session inside a git repository (or initialize one), and confirm the agent actually edited files.

**Edits fail with `permission_required`**
Expected when permissions are set to `ask`. Approve with `opencode_reply_permission` or relax the rule in `opencode.json`.

## Files

- `src/index.mjs` — config, HTTP/MCP transport, lifecycle.
- `src/opencode.mjs` — OpenCode REST client, server supervisor, turn collection.
- `src/tools.mjs` — MCP tool definitions.
- `src/bridgeConfig.mjs` — app-managed folder allowlist (watched file).
- `service.sh` — macOS LaunchAgent installer/controller.
- `.env.example` — copy to `.env` for local settings.

# Setting up MCP Tunnel on another Mac

This is the end-to-end checklist for getting a working setup on a fresh machine, or
for adding a **second ChatGPT account** that drives its own local MCP server.

Everything here is generic. Your tunnel IDs, API keys and local paths stay on your
machine and must never be committed.

---

## 1. What you need

| Requirement | Notes |
| --- | --- |
| macOS 13+ | The app is a native Swift menu-bar app |
| A ChatGPT workspace with custom MCP plugins | Write access is required for tools that change files |
| An OpenAI **tunnel** | Created in [OpenAI Platform → Tunnels](https://platform.openai.com/settings/organization/tunnels) |
| A runtime key | Scoped to **Tunnels: Read and Use** — do not use an org admin key |
| The local MCP server | e.g. the OpenCode bridge in `tools/opencode-bridge`, or any Streamable-HTTP MCP server |

## 2. Install the app

Download the notarized DMG from
[Releases](https://github.com/durdevic/mcptunnel/releases/latest), or build locally:

```bash
APP_VERSION=1.1.1 APP_BUILD_NUMBER=11 ./build_app.sh "$PWD/dist/MCPTunnel.app"
```

To build **and** install over `/Applications/MCPTunnel.app` in one step:

```bash
./install_local.sh
```

It takes the next patch after the newest tag, signs, quits the running app, backs up
the previous build as `/Applications/MCPTunnel-<version>.app`, installs and launches.
Use `--version x.y.z` to force a version, `--build-only` to skip installing.

> **Version numbers matter.** `build_app.sh` falls back to an old default version.
> If you build below the latest published release, the in-app updater will offer to
> "update" over your build. Always pass `APP_VERSION` above the current release, or
> build from a tag.

## 3. Create the tunnel

1. Open <https://platform.openai.com/settings/organization/tunnels> and create a tunnel.
2. Copy the **tunnel ID** (`tunnel_…`) and create a **runtime key** with Tunnels
   Read and Use permissions.
3. Treat both as secrets: the key goes into the app's Keychain-backed profile, never
   into git, a README, or a screenshot.

## 4. Add the app profile

In **MCP Tunnel → App Profiles & Variables → +**:

| Field | Example | Rules |
| --- | --- | --- |
| Display name | `OpenCode local` | Free text |
| Profile ID | `opencode-2` | Unique, letters/numbers/`-`/`_` |
| OpenAI Tunnel ID | `tunnel_…` | **One tunnel ID per running profile.** Never reuse the same tunnel ID in two profiles or on two machines at once |
| Control Plane API Key | `…` | Tunnels Read/Use key |
| Local MCP Server URL | `http://127.0.0.1:19505/mcp` | `https://` anywhere, or `http://` **only** for loopback (`127.0.0.1`, `localhost`, `::1`) |
| Target MCP Bearer Token | optional | Only if the local server requires `Authorization: Bearer …` |
| Health Port | blank / `0` | Automatic free port at start. Set an explicit value only if you need a stable port; explicit ports must be unique among running profiles |

Two profiles started at the same time need different local MCP ports. Health ports
are allocated automatically unless you set one explicitly.

## 5. Serve the local MCP server

Using the bundled OpenCode bridge as the example:

```bash
cd tools/opencode-bridge
npm install
cp .env.example .env
```

Edit `.env`:

```sh
OPENCODE_DEFAULT_DIRECTORY="/Users/you/Documents/Projects/my-repo"
OPENCODE_ALLOWED_DIRECTORIES="/Users/you/Documents/Projects"
OPENCODE_MODEL="opencode/deepseek-v4.1-flash-free"
OPENCODE_BRIDGE_PORT="19505"          # must match the profile's Local MCP Server URL
# Only needed if the opencode CLI is not on PATH (desktop app ships one):
OPENCODE_BIN="/Applications/OpenCode.app/Contents/Resources/opencode-cli"
```

> **Quote every value that contains a space.** `service.sh` sources `.env` with bash,
> so an unquoted path like `/Users/you/My Repo` is executed as a command and install
> fails with `command not found`. Quoted values work for both bash and
> `node --env-file`.

Install it as a login service and verify:

```bash
./service.sh install
./service.sh status
curl -s http://127.0.0.1:19505/healthz
# {"ok":true,"bridge":"0.1.0","opencode":{"url":"http://127.0.0.1:4097","ready":true},...}
```

A second bridge instance needs its own `OPENCODE_BRIDGE_PORT` *and* its own
`OPENCODE_PORT` (e.g. `19506` / `4098`). `service.sh` manages a single instance, so a
second one needs its own LaunchAgent label.

## 6. Start the tunnels you want

**Status tab → Tunnels card**:

- each profile has a checkbox, a status dot, and its own **Start/Stop** button;
- **Start Selected (n)** starts exactly the ticked apps that are not already running;
- **Stop Selected** stops the ticked ones;
- **Select All / Select None** toggles the whole list;
- the checklist is pre-seeded from apps with *auto-start* enabled.

The menu-bar popover mirrors this: every profile chip has its own ▶/■ toggle.

For the local OpenCode bridge installed with `service.sh install`, MCP Tunnel
checks the bridge while its profile is selected or its tunnel is running. It
tries to restart the login service after two failed checks, once per outage.
Select the OpenCode profile and use **Status → Connection Info → Restart OpenCode
Bridge** to restart it manually or retry after a failed recovery.

> There is **no CLI or URL scheme** to start a tunnel: the menu-bar app must be
> running and the tunnel started from its UI (or by the *auto-start on launch*
> setting). Anything that reports "tunnel client not connected" usually means the
> app is open but the profile was never started.

## 7. Connect ChatGPT

1. Start the tunnel and confirm the dot is **green** (Connected).
2. Open [ChatGPT → Plugins](https://chatgpt.com/plugins) → **Add custom MCP server**.
3. Name it, choose connection type **Tunnel**, and paste the tunnel ID.
4. Authentication: **OAuth or no authentication** unless your bridge enforces a
   bearer token at the MCP endpoint itself (the tunnel already authenticates the client).
5. Save, then enable the plugin in a chat and call a read-only tool first, e.g.
   `opencode_status`.

> **"App setup was rate limited".** ChatGPT rate-limits custom app creation. It also
> fails when the tunnel client is not connected. Start the tunnel first, then wait
> 5–10 minutes between attempts — retrying immediately restarts the cooldown.

## 8. Ports reference

| Port | Used by |
| --- | --- |
| `19501` | Instagram Edits (MetaPilot) preset |
| `19503` | OpenCode bridge default (`OPENCODE_BRIDGE_PORT`) |
| `19505` | Example second bridge instance |
| `4097` | `opencode serve`, spawned by the bridge (`OPENCODE_PORT`) |
| auto | Per-profile health/UI port inside the app; blank/`0` means automatic |

## 9. Reaching a server on another machine

The app deliberately refuses non-loopback `http://` URLs, because a bearer token
would cross the network in clear text. Use an SSH forward instead:

```bash
ssh -N -L 19505:127.0.0.1:19503 you@other-mac
```

Then set the profile's Local MCP Server URL to `http://127.0.0.1:19505/mcp`. The
hop is encrypted and the target still looks like loopback to the app.

## 10. Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `0 of N tunnels running`, dots red | The app is open but no profile was started |
| `Health port 8081 is already used by '…'` | Two running profiles share an **explicit** health port — clear one (blank = auto) |
| `Enter a tunnel ID, runtime API key, loopback HTTP or HTTPS MCP URL…` | Missing key/ID, or a non-loopback `http://` URL |
| Tunnel connects but tool calls fail | Local MCP is down — check `curl http://127.0.0.1:<port>/healthz` |
| `command not found` during `service.sh install` | Unquoted `.env` value containing a space |
| Keychain prompt after installing a local build | The binary was re-signed; choose **Always Allow** once |
| ChatGPT says "rate limited" | Start the tunnel, wait 5–10 min, retry once |
| Update banner offers an older version | Local build used a lower `APP_VERSION` than the release |

## 11. Security

- Keep every MCP server bound to `127.0.0.1`; never port-forward it to the internet.
- A bridge that exposes file edits or shell access is equivalent to handing over a
  terminal as your user. Keep `*_ALLOWED_DIRECTORIES` narrow — never `$HOME` or `/`.
- Prefer `permission: ask` for `edit`/`bash` in the MCP server's own config so remote
  callers must request approval.
- Rotate the runtime key if it ever leaves the machine (screenshot, chat, git).

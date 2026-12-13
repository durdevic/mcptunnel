# MCP Tunnel (macOS)

**Edit in ChatGPT. Save Codex for coding.**

A native macOS application that connects local Mac applications (Instagram Edits, Blender, custom MCP servers) to ChatGPT so you can offload creative workflows and keep Codex focused on programming.

<p align="center">
  <img src="Resources/app-screenshot.png" alt="MCP Tunnel - Configuration & Controls" width="580" />
</p>

> 🍀 **Brought to you by [Uros](https://x.com/lucky_uros) ([X](https://x.com/lucky_uros) · [Instagram](https://instagram.com/uros_luckynote)) at [Luckynote](https://luckynote.io?ref=mcptunnel)** — The all-in-one digital workspace that unifies your notes, bookmarks, and tasks.

![macOS 13+](https://img.shields.io/badge/platform-macOS%2013%2B-blue)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9%2B-orange)
![Apple Notarized](https://img.shields.io/badge/Apple-Notarized-brightgreen)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

MCP Tunnel’s source code is released under the [MIT License](LICENSE).
![Sponsored by Luckynote](https://img.shields.io/badge/by-Luckynote.io-emerald)
[![Buy Me A Coffee](https://img.shields.io/badge/Buy%20Me%20A%20Coffee-Uros%20is%20Artist-FFDD00?style=flat&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/qkigmtazk)

---

## 🚀 Quickstart

1. Download the notarized DMG from [GitHub Releases](https://github.com/durdevic/mcptunnel/releases/latest).
2. Open it and drag MCP Tunnel into Applications.
3. Open MCP Tunnel and choose the Edits or Blender preset, or enter your local MCP server URL.
4. In OpenAI Platform, associate your tunnel with the ChatGPT workspace you want to use. Enter the tunnel ID and a restricted runtime key with Tunnels Read and Use permissions in MCP Tunnel.
5. Once the tunnel is connected, open [ChatGPT Plugins](https://chatgpt.com/plugins), choose Add custom MCP server, and select Tunnel. Select the resulting plugin in chat to use your local tools.

> [!TIP]
> **Edits (MetaPilot) Users — Access Token Resets:**
> The macOS Edits app frequently resets its local MCP access token (e.g. after restarting the app, rebooting, or receiving updates).
> If your tunnel connects but tool calls fail or logs show `ERROR failed to connect to mcp: Forbidden (403)`:
> 1. In **Edits**, open **Settings (⌘,)** → **Automation** tab and copy the **Access token**.
> 2. In **MCP Tunnel**, open **App Profiles & Variables**, paste the new token into **Target MCP Bearer Token**, and click **Save Profile**.

Editing requires a ChatGPT workspace that supports custom plugins with write access.
Some plans share a [usage allowance with Codex](https://help.openai.com/en/articles/20001625-understanding-chatgpt-and-codex-usage-limits).

---

## 🛠 Development & Building

### Requirements
- macOS 13.0 (Ventura) or later
- Xcode 15+ / Swift 5.9+ Command Line Tools
- Apple Developer ID Application certificate (for distribution)

### Build Locally
```bash
./build_app.sh
```
Creates a universal, locally signed app at dist/MCPTunnel.app. Pass an unused absolute .app path to pick a different location. Both architectures use pinned OpenAI helper artifacts verified by SHA-256.

> [!IMPORTANT]
> `build_app.sh` falls back to an old default version. Pass `APP_VERSION` and
> `APP_BUILD_NUMBER` above the current published release, otherwise the in-app
> updater will offer to replace your build with the released version.

### Update the app on this Mac

```bash
./install_local.sh                  # build next patch, sign, install, launch
./install_local.sh --version 1.2.0  # explicit version
./install_local.sh --build-only     # build into dist/ without touching /Applications
```

The script derives the version from the newest `v*` tag (tag `v1.1.0` → builds
`1.1.1`), signs with your Developer ID (`CODESIGN_IDENTITY` overrides the
auto-detected identity), quits the running app, keeps the previous build at
`/Applications/MCPTunnel-<old version>.app`, installs, verifies the signature and
relaunches. Running tunnels drop when the app quits; start the ones you need again
from **Status → Tunnels** (auto-start profiles reconnect on their own).

### Run several tunnels, and choose which ones start

Every app profile keeps its own start/stop control. In **Status → Tunnels** you can
tick the apps you want and use **Start Selected (n)** / **Stop Selected**, or press
**Select All / None**; the checklist is pre-seeded from profiles with auto-start on.
The menu bar popover shows the same per-profile ▶/■ toggle on each chip, so you never
have to start everything to reach one app.

To set this up on a second Mac, or for a second ChatGPT account, follow
[SETUP.md](SETUP.md) — it covers tunnel creation, profile fields, health-port rules,
bridge configuration, the ChatGPT plugin step, and the failure modes that are easy
to hit.

### Let ChatGPT edit code with OpenCode

`tools/opencode-bridge/` is a small MCP server that exposes a local [OpenCode](https://opencode.ai) agent. Point an MCP Tunnel profile at it and ChatGPT can edit files directly (no OpenCode model calls) or delegate multi-step coding tasks to OpenCode and review the resulting diff.

```bash
cd tools/opencode-bridge
npm install
cp .env.example .env     # set OPENCODE_DEFAULT_DIRECTORY and OPENCODE_MODEL
./service.sh install     # starts at login and restarts on failure
```

Then add `http://127.0.0.1:19503/mcp` as a new MCP Tunnel app profile (the onboarding also has an **OpenCode Agent** preset). Multiple tunnels can run at once; each profile has its own start/stop and status. For bridge profiles, **Workspace Folders** in the profile editor controls which directories the bridge may touch — changes apply live. `.env` and logs live outside git under `~/Library/Logs/opencode-bridge/`. See [tools/opencode-bridge/README.md](tools/opencode-bridge/README.md) for configuration, security notes, and troubleshooting.

### Sign, Notarize & Package Release

Set CODESIGN_IDENTITY to your Developer ID Application identity and NOTARY_PROFILE to your notarytool Keychain profile. Set APP_VERSION and APP_BUILD_NUMBER for the intended release.

```bash
./sign_and_notarize.sh --notarize
```

The script creates a signed and notarized ZIP and DMG in dist/. An optional absolute output directory lets you keep releases separate. Check both native architectures and complete an Edits tool call before uploading the assets to GitHub Releases.

### Build a release on GitHub Actions

`.github/workflows/release.yml` builds, signs, notarizes, and publishes a release on a GitHub-hosted macOS runner. It runs on a `v*` tag or manually from **Actions → Release macOS app → Run workflow** (version, optional build number, publish toggle).

Add these repository secrets first (Settings → Secrets and variables → Actions):

| Secret | Value |
| --- | --- |
| `MACOS_CERTIFICATE` | Base64 of your Developer ID Application `.p12` (`base64 -i cert.p12`) |
| `MACOS_CERTIFICATE_PASSWORD` | Password used when exporting the `.p12` |
| `KEYCHAIN_PASSWORD` | Any random password for the temporary CI keychain |
| `MACOS_SIGNING_IDENTITY` | e.g. `Developer ID Application: Uros Durdevic (WR2MB7Q9R5)` |
| `ASC_KEY_ID` | App Store Connect API key ID |
| `ASC_ISSUER_ID` | App Store Connect issuer ID |
| `ASC_PRIVATE_KEY` | Contents of the `AuthKey_*.p8` file |

Then either run the workflow manually or push a tag:

```bash
git tag v1.0.9
git push origin v1.0.9
```

The workflow uploads the ZIP, DMG, and `SHA256SUMS.txt` to the GitHub Release. Public repositories use free macOS runner minutes; private repositories consume Actions minutes.

To build locally and publish manually instead:

```bash
APP_VERSION=1.0.9 APP_BUILD_NUMBER=10 ./sign_and_notarize.sh --notarize "$PWD/dist/v1.0.9"
gh release create v1.0.9 dist/v1.0.9/* --generate-notes
```

---

## 📂 Project Structure

```
MCPTunnel/
├── Package.swift                    # SwiftPM manifest
├── entitlements.plist               # Hardened Runtime entitlements
├── build_app.sh                     # Local build & packaging script
├── sign_and_notarize.sh             # Code signing & Apple Notarization pipeline
├── tools/
│   └── opencode-bridge/             # Optional MCP bridge: let ChatGPT drive OpenCode
├── Resources/
│   └── AppIcon.icns                 # High-resolution native icon asset
└── Sources/MCPTunnel/
    ├── MCPTunnelApp.swift           # @main app & MenuBarExtra controller
    ├── Models/
    │   └── TunnelConfig.swift       # Multi-profile configuration & persistence
    ├── Services/
    │   ├── TunnelProcessManager.swift # Process lifecycle, health checks & polling
    │   ├── TunnelBinaryManager.swift  # Zero-download binary manager & GitHub update check
    │   └── WindowManager.swift      # Multi-window controller (Settings, Onboarding)
    └── Views/
        ├── MenuBarView.swift        # Compact menu bar popover
        ├── SettingsView.swift       # Full settings, profile manager & live log console
        └── OnboardingView.swift     # 3-Step first-run onboarding wizard
```

---

## 💡 Troubleshooting & FAQ

### "Tunnel client not connected" / ChatGPT says the app setup was rate limited
Start the tunnel first: the app being open is not enough, and there is no CLI to
start it. Then retry the ChatGPT plugin only after the profile dot is green —
custom app creation is rate limited, and a failed setup attempt restarts the
cooldown (wait 5–10 minutes). See [SETUP.md](SETUP.md#10-troubleshooting).

### macOS asks for Keychain access after a local build
Locally built or re-signed binaries have a different signature than the notarized
release, so macOS asks once for the profile credentials stored in Keychain. Choose
**Always Allow**.

### Edits (MetaPilot) returns `403 Forbidden` / MCP initialize fails
The macOS Edits app frequently regenerates/rotates its local MCP access token (after app restarts, updates, or Mac reboots). When this happens, OpenAI's tunnel connects to OpenAI servers, but calls to your local Edits server will fail with:
```
ERROR failed to connect to mcp component=mcpclient error="calling \"initialize\": sending \"initialize\": Forbidden"
```
**Fix:**
1. In **Edits**, go to **Settings (⌘,)** → **Automation** tab.
2. Copy the **Access token**.
3. In **MCP Tunnel**, open **App Profiles & Variables**, paste it into **Target MCP Bearer Token**, and click **Save Profile**.
4. Restart or toggle the tunnel.

---

## 🔒 Security & Privacy

- OpenAI runtime keys and custom MCP bearer tokens are stored in macOS Keychain and supplied to the bundled helper at runtime. On the default local Edits preset, the app can request access to Edits’ existing Keychain item.
- On upgrade, MCP Tunnel migrates legacy saved credentials and removes matching app-generated YAML. Review old YAML for renamed or deleted profiles and rotate keys that were previously stored in plaintext.
- See [SECURITY.md](SECURITY.md) for private reporting.

## License

[MCP Tunnel](LICENSE) is MIT-licensed. The bundled [OpenAI tunnel-client](https://github.com/openai/tunnel-client) is Apache 2.0. The release binaries include its license, notices, and dependency licenses. The Edits and Blender marks identify their respective apps and retain their own terms.

---

## ☕ Support the Project

If MCP Tunnel helps with your workflow, you can support my work:

- ☕ **Buy Me a Coffee**: [buymeacoffee.com/qkigmtazk](https://buymeacoffee.com/qkigmtazk)
  [![Buy Me A Coffee](https://img.shields.io/badge/Buy%20Me%20A%20Coffee-Uros%20is%20Artist-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/qkigmtazk)

- 🍀 **To Support - Try Luckynote**: **[Luckynote](https://luckynote.io?ref=mcptunnel)** — the unified digital workspace for notes, bookmarks, and tasks.

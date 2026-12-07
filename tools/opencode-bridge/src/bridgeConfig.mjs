import { readFileSync, unwatchFile, watchFile } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

export function bridgeConfigPath() {
  if (process.env.OPENCODE_BRIDGE_CONFIG) return process.env.OPENCODE_BRIDGE_CONFIG;
  if (process.platform === "darwin") {
    return join(
      homedir(),
      "Library",
      "Application Support",
      "MCPTunnel",
      "opencode-bridge.json",
    );
  }
  if (process.platform === "win32") {
    const base = process.env.APPDATA || join(homedir(), "AppData", "Roaming");
    return join(base, "MCPTunnel", "opencode-bridge.json");
  }
  const base = process.env.XDG_CONFIG_HOME || join(homedir(), ".config");
  return join(base, "mcptunnel", "opencode-bridge.json");
}

/**
 * Returns an array of allowed directory strings, or null when the file is
 * missing or invalid. The file is written by the MCP Tunnel macOS app.
 */
export function readBridgeConfig() {
  try {
    const parsed = JSON.parse(readFileSync(bridgeConfigPath(), "utf8"));
    if (!Array.isArray(parsed?.allowedDirectories)) return null;
    return parsed.allowedDirectories.filter((entry) => typeof entry === "string");
  } catch {
    return null;
  }
}

export function watchBridgeConfig(onChange) {
  const file = bridgeConfigPath();
  const listener = () => onChange(readBridgeConfig());
  watchFile(file, { interval: 1000 }, listener);
  return () => unwatchFile(file, listener);
}

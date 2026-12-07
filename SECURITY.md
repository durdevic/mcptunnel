# Security reports

Please report suspected security issues privately through the repository’s
[GitHub Security Advisories](https://github.com/durdevic/mcptunnel/security/advisories/new).
Include the app version, macOS version and a brief description. Keep API keys,
bearer tokens and private MCP data out of the report.

## Keeping secrets out of the repository

- Never commit `.env` files, API keys, tunnel IDs, bearer tokens, Apple signing
  keys (`.p8`, `.p12`, `.pem`, `.key`) or logs that may contain them.
- `tools/opencode-bridge/.env` is gitignored; use `.env.example` for placeholders.
- MCPTunnel stores runtime keys and bearer tokens in the macOS Keychain. The
  JSON configuration intentionally does not persist them.
- CI runs `gitleaks` on pushes and pull requests. If a secret was committed,
  rotate it first, then rewrite history and force-push.


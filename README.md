# cc-switch-key

[English](README.md) | [简体中文](README.zh-CN.md)

Switch Claude Code API keys instantly without editing `settings.json` every time.

## Project Intent

`cc-switch-key` is designed for teams and individual developers who:

- run Claude Code through a gateway/proxy endpoint;
- manage multiple API keys (e.g. `default`, `cheap`, `premium`, `team-a`);
- want fast key switching for cost control, quota fallback, or environment separation;
- want installation to be one command on macOS/Linux or Windows.

Instead of rewriting `ANTHROPIC_API_KEY` or manually editing Claude settings, this project installs:

1. a `cc-key` CLI for key management;
2. an `apiKeyHelper` script used by Claude Code;
3. settings wiring (`apiKeyHelper`, `ANTHROPIC_BASE_URL`, TTL).

After setup, switching keys is as simple as:

```bash
cc-key use cheap
```

## How It Works

The installer creates these runtime files in `~/.claude` (`%USERPROFILE%\.claude` on Windows):

- `bin/cc-key` (or `cc-key.ps1` + `cc-key.cmd`)
- `bin/get-gateway-key.sh` (or `get-gateway-key.ps1` + `.cmd`)
- `keys/<name>.key`
- `current-channel`
- `settings.json` (user scope) or `./.claude/settings.json` (project scope)

Claude Code calls `apiKeyHelper`, which reads `current-channel`, loads the matching key file, and outputs **only the key** to stdout.

## Features

- One-click installer for:
  - macOS/Linux: `install-cc-key-switch.sh`
  - Windows: `Install-cc-key-switch.ps1`
- User or project settings scope (`user` / `project`)
- Multi-key lifecycle via `cc-key`:
  - `list`, `status`, `use`, `show`, `add`, `remove`
- Optional environment override cleanup (`--unset-overrides` / `-UnsetOverrides`)
- Safer key name policy (allowed: `A-Z a-z 0-9 . _ -`)
- Basic shell integration:
  - zsh / bash / profile fallback
  - fish config support (macOS/Linux script)

## Requirements

### macOS / Linux

- `bash`
- `python3` (or `python`) for robust JSON merge into `settings.json`

### Windows

- PowerShell (Windows PowerShell or PowerShell 7)
- Execution policy that allows running this installer command

## Quick Start

### macOS / Linux

```bash
chmod +x install-cc-key-switch.sh
./install-cc-key-switch.sh --base-url https://gateway.example.com/anthropic
```

Non-interactive example:

```bash
./install-cc-key-switch.sh \
  --base-url https://gateway.example.com/anthropic \
  --scope user \
  --ttl-ms 1000 \
  --init-keys default,cheap,premium \
  --no-prompt \
  --unset-overrides
```

### Windows (PowerShell)

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
.\Install-cc-key-switch.ps1 -BaseUrl "https://gateway.example.com/anthropic"
```

Non-interactive example:

```powershell
.\Install-cc-key-switch.ps1 \
  -BaseUrl "https://gateway.example.com/anthropic" \
  -Scope user \
  -TtlMs 1000 \
  -InitKeys "default,cheap,premium" \
  -NoPrompt \
  -UnsetOverrides
```

## Verify Installation

```bash
cc-key status
cc-key list
claude /status
```

> On Windows, reopen terminal after PATH changes if `cc-key` is not found in current session.

## Daily Usage

Add key from hidden prompt:

```bash
cc-key add premium
```

Add key from stdin (CI/script friendly):

```bash
echo "sk-ant-..." | cc-key add premium --stdin
```

Switch active key:

```bash
cc-key use premium
```

Check current key (masked):

```bash
cc-key status
```

Reveal full key intentionally:

```bash
cc-key show --reveal
```

Remove non-active key:

```bash
cc-key remove cheap
```

## CLI Options

### `install-cc-key-switch.sh`

- `--base-url <URL>`: required
- `--ttl-ms <ms>`: cache TTL for `apiKeyHelper` (default `1000`)
- `--scope user|project`: write settings to user or current project
- `--init-keys <a,b,c>`: key names to initialize/prompt
- `--no-prompt`: install tooling without key input
- `--unset-overrides`: append env cleanup in shell rc

### `Install-cc-key-switch.ps1`

- `-BaseUrl <URL>`
- `-TtlMs <ms>`
- `-Scope user|project`
- `-InitKeys "a,b,c"`
- `-NoPrompt`
- `-UnsetOverrides`
- `-Help`

## Key Name Rules

For security and predictable file mapping, key names must match:

```text
^[A-Za-z0-9._-]+$
```

Examples:

- valid: `default`, `team-a`, `prod_01`, `tier.2`
- invalid: `../prod`, `my key`, `team/a`

## Security Notes

- Key files are stored under the local user profile in plain text files.
- `cc-key show` is masked by default; `--reveal` prints full secret.
- `--unset-overrides` / `-UnsetOverrides` helps avoid stale `ANTHROPIC_API_KEY` or `ANTHROPIC_AUTH_TOKEN` overriding helper behavior.
- Do **not** commit `.claude/keys` or any local key files to git.

## Troubleshooting

### 1) `cc-key: command not found`

- Open a new terminal, or manually export path:
  - macOS/Linux: `export PATH="$HOME/.claude/bin:$PATH"`
- On Windows, restart terminal after installer updates User PATH.

### 2) Claude still uses old key

- Check active channel: `cc-key status`
- Confirm key file exists: `cc-key list`
- Ensure no hard-coded env override:
  - `ANTHROPIC_API_KEY`
  - `ANTHROPIC_AUTH_TOKEN`

### 3) `apiKeyHelper error: missing key file`

- The value in `current-channel` points to a key name that has no matching `.key` file.
- Fix by switching to an existing key:
  - `cc-key use default`
  - or add the missing key with `cc-key add <name>`

### 4) Invalid key name errors

- Rename keys to allowed character set: letters, numbers, `.`, `_`, `-`.

## Uninstall (Manual)

1. Remove generated local files:
   - `~/.claude/bin/cc-key*`
   - `~/.claude/bin/get-gateway-key*`
   - `~/.claude/keys/`
   - `~/.claude/current-channel`
2. Clean PATH / profile lines added by installer.
3. Remove `apiKeyHelper` and related env keys from Claude `settings.json` if no longer needed.

---

If you want, I can also add a small architecture diagram (`docs/architecture.md`) and a minimal FAQ section for team onboarding.

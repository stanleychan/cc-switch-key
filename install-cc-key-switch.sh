#!/usr/bin/env bash
set -euo pipefail

# ----------------------------
# install-cc-key-switch.sh
# ----------------------------

SCRIPT_NAME="$(basename "$0")"
HOME_CLAUDE="${HOME}/.claude"
BIN_DIR="${HOME_CLAUDE}/bin"
KEY_DIR="${HOME_CLAUDE}/keys"
CURRENT_FILE="${HOME_CLAUDE}/current-channel"

DEFAULT_TTL_MS="1000"
SCOPE="user" # user|project
TTL_MS="$DEFAULT_TTL_MS"
BASE_URL=""
INIT_KEYS="default" # comma-separated
NO_PROMPT="0"
UNSET_OVERRIDES="0"

help() {
  cat <<'EOF'
Usage:
  install-cc-key-switch.sh --base-url <URL> [options]

Options:
  --base-url <URL>         Required. Your gateway base URL (same host).
                          Examples:
                            https://gateway.example.com
                            https://gateway.example.com/anthropic

  --ttl-ms <ms>            apiKeyHelper cache TTL in milliseconds (default: 1000)

  --scope user|project     Where to write Claude settings (default: user)
                          user    -> ~/.claude/settings.json
                          project -> ./.claude/settings.json (in current dir)

  --init-keys <list>       Comma-separated key names to create/prompt (default: "default")
                          Example: --init-keys default,cheap,premium

  --no-prompt              Do not prompt for key contents; only install tooling/config

  --unset-overrides        Append "unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN" to your shell rc
                          (Recommended if you previously exported them; they override apiKeyHelper)

  -h, --help               Show this help

After install:
  cc-key list
  cc-key add cheap
  cc-key use cheap
  cc-key status
  cc-key show --reveal

Notes:
  - Claude Code settings scopes & locations:
    ~/.claude/settings.json (User), .claude/settings.json (Project)  [official docs]
  - apiKeyHelper output is sent as BOTH Authorization and X-Api-Key headers; TTL via
    CLAUDE_CODE_API_KEY_HELPER_TTL_MS.  [official docs]
EOF
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

have_cmd() { command -v "$1" >/dev/null 2>&1; }

is_valid_key_name() {
  [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]]
}

validate_key_name() {
  local name="$1"
  local context="${2:-key name}"
  if ! is_valid_key_name "$name"; then
    die "Invalid ${context} '${name}'. Allowed chars: A-Z a-z 0-9 . _ -"
  fi
}

validate_init_keys() {
  local raw="$1"
  IFS=',' read -r -a keys <<<"$raw"
  local name
  for name in "${keys[@]}"; do
    name="$(echo "$name" | tr -d ' \t\r\n')"
    [[ -n "$name" ]] || continue
    validate_key_name "$name" "init key name"
  done
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
    --base-url)
      [[ $# -ge 2 ]] || die "Missing value for --base-url"
      BASE_URL="${2:-}"
      shift 2
      ;;
    --ttl-ms)
      [[ $# -ge 2 ]] || die "Missing value for --ttl-ms"
      TTL_MS="${2:-}"
      shift 2
      ;;
    --scope)
      [[ $# -ge 2 ]] || die "Missing value for --scope"
      SCOPE="${2:-}"
      shift 2
      ;;
    --init-keys)
      [[ $# -ge 2 ]] || die "Missing value for --init-keys"
      INIT_KEYS="${2:-}"
      shift 2
      ;;
    --no-prompt)
      NO_PROMPT="1"
      shift 1
      ;;
    --unset-overrides)
      UNSET_OVERRIDES="1"
      shift 1
      ;;
    -h | --help)
      help
      exit 0
      ;;
    *) die "Unknown argument: $1 (use --help)" ;;
    esac
  done

  [[ -n "$BASE_URL" ]] || die "--base-url is required (use --help)"
  [[ "$SCOPE" == "user" || "$SCOPE" == "project" ]] || die "--scope must be user|project"
  [[ "$TTL_MS" =~ ^[0-9]+$ ]] || die "--ttl-ms must be an integer"
  validate_init_keys "$INIT_KEYS"
}

ensure_dirs() {
  mkdir -p "$BIN_DIR" "$KEY_DIR"
  chmod 700 "$HOME_CLAUDE" "$BIN_DIR" "$KEY_DIR" || true

  touch "$CURRENT_FILE"
  chmod 600 "$CURRENT_FILE" || true
  if [[ ! -s "$CURRENT_FILE" ]]; then
    echo -n "default" >"$CURRENT_FILE"
  fi
}

write_cc_key_tool() {
  cat >"${BIN_DIR}/cc-key" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="$HOME/.claude"
KEY_DIR="$BASE_DIR/keys"
CURRENT_FILE="$BASE_DIR/current-channel"

usage() {
  cat <<USAGE
cc-key - manage Claude gateway keys (name -> key content), used by apiKeyHelper

Usage:
  cc-key list
  cc-key status
  cc-key use <name>
  cc-key show [<name>] [--reveal]
  cc-key add <name> [--stdin]
  cc-key remove <name>
  cc-key help

Behavior:
  - Keys stored at: ~/.claude/keys/<name>.key
  - Current key name stored at: ~/.claude/current-channel
  - 'show' defaults to masked output; use --reveal for full key.

USAGE
}

ensure_dirs() {
  mkdir -p "$KEY_DIR"
  chmod 700 "$BASE_DIR" "$KEY_DIR" 2>/dev/null || true
  touch "$CURRENT_FILE"
  chmod 600 "$CURRENT_FILE" 2>/dev/null || true
}

key_path() { echo "$KEY_DIR/$1.key"; }

assert_key_name() {
  local name="${1:-}"
  local context="${2:-key name}"
  [[ -n "$name" ]] || { echo "Missing ${context}" >&2; exit 2; }
  if [[ ! "$name" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "Invalid ${context}: '$name'. Allowed chars: A-Z a-z 0-9 . _ -" >&2
    exit 2
  fi
}

mask_key() {
  local k="$1"
  local n="${#k}"
  if (( n <= 8 )); then
    echo "****"
  else
    echo "${k:0:4}…${k:n-4:4}"
  fi
}

read_current() {
  if [[ -f "$CURRENT_FILE" ]]; then
    tr -d ' \t\r\n' < "$CURRENT_FILE" || true
  fi
}

cmd_list() {
  ensure_dirs
  ls -1 "$KEY_DIR" 2>/dev/null | sed -n 's/\.key$//p' | sort || true
}

cmd_status() {
  ensure_dirs
  local cur
  cur="$(read_current)"
  if [[ -z "${cur:-}" ]]; then
    echo "Current: (not set)"
    exit 0
  fi
  local p
  p="$(key_path "$cur")"
  if [[ ! -f "$p" ]]; then
    echo "Current: $cur (missing key file: $p)"
    exit 1
  fi
  local key
  key="$(tr -d '\r\n' < "$p")"
  echo "Current: $cur"
  echo "Key: $(mask_key "$key")"
}

cmd_use() {
  ensure_dirs
  local name="${1:-}"
  [[ -n "$name" ]] || { usage; exit 2; }
  assert_key_name "$name"
  local p
  p="$(key_path "$name")"
  [[ -f "$p" ]] || { echo "No such key: $name ($p)"; exit 1; }
  echo -n "$name" > "$CURRENT_FILE"
  chmod 600 "$CURRENT_FILE" 2>/dev/null || true
  echo "Switched to: $name"
}

cmd_show() {
  ensure_dirs
  local name=""
  local reveal="0"

  for a in "$@"; do
    if [[ "$a" == "--reveal" ]]; then
      reveal="1"
    elif [[ -z "$name" ]]; then
      name="$a"
    else
      usage; exit 2
    fi
  done

  if [[ -z "$name" ]]; then
    name="$(read_current)"
  fi
  [[ -n "${name:-}" ]] || { echo "No key selected. Use: cc-key use <name>"; exit 1; }
  assert_key_name "$name"

  local p
  p="$(key_path "$name")"
  [[ -f "$p" ]] || { echo "No such key: $name ($p)"; exit 1; }

  local key
  key="$(tr -d '\r\n' < "$p")"

  echo "Name: $name"
  if [[ "$reveal" == "1" ]]; then
    echo "Key: $key"
  else
    echo "Key: $(mask_key "$key")"
    echo "(use --reveal to print full key)"
  fi
}

cmd_add() {
  ensure_dirs
  local name="${1:-}"
  local mode="${2:-}"
  [[ -n "$name" ]] || { usage; exit 2; }
  assert_key_name "$name"

  local p
  p="$(key_path "$name")"

  if [[ "${mode:-}" == "--stdin" ]]; then
    local key
    key="$(cat | tr -d '\r\n')"
    [[ -n "$key" ]] || { echo "Empty key from stdin"; exit 1; }
    printf "%s" "$key" > "$p"
  else
    local key
    read -r -s -p "Enter key for '$name': " key
    echo
    [[ -n "$key" ]] || { echo "Empty key"; exit 1; }
    printf "%s" "$key" > "$p"
  fi

  chmod 600 "$p"
  echo "Saved: $name ($p)"
}

cmd_remove() {
  ensure_dirs
  local name="${1:-}"
  [[ -n "$name" ]] || { usage; exit 2; }
  assert_key_name "$name"

  local cur
  cur="$(read_current)"
  if [[ "$cur" == "$name" ]]; then
    echo "Refuse to remove current key '$name'. Switch first: cc-key use <other>"
    exit 1
  fi

  local p
  p="$(key_path "$name")"
  [[ -f "$p" ]] || { echo "No such key: $name"; exit 1; }
  rm -f "$p"
  echo "Removed: $name"
}

main() {
  local cmd="${1:-}"
  shift || true

  case "$cmd" in
    list)   cmd_list "$@" ;;
    status) cmd_status "$@" ;;
    use)    cmd_use "$@" ;;
    show)   cmd_show "$@" ;;
    add)    cmd_add "$@" ;;
    remove) cmd_remove "$@" ;;
    help|-h|--help|"") usage ;;
    *) echo "Unknown command: $cmd"; usage; exit 2 ;;
  esac
}

main "$@"
EOF

  chmod +x "${BIN_DIR}/cc-key"
}

write_api_key_helper() {
  cat >"${BIN_DIR}/get-gateway-key.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="$HOME/.claude"
KEY_DIR="$BASE_DIR/keys"
CURRENT_FILE="$BASE_DIR/current-channel"

name="$(cat "$CURRENT_FILE" 2>/dev/null | tr -d ' \t\r\n' || true)"
[[ -n "${name:-}" ]] || name="default"

if [[ ! "$name" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "apiKeyHelper error: invalid key name '$name' in $CURRENT_FILE" >&2
  exit 2
fi

key_file="$KEY_DIR/$name.key"
if [[ ! -f "$key_file" ]]; then
  echo "apiKeyHelper error: missing key file for '$name' at $key_file" >&2
  exit 2
fi

tr -d '\r\n' < "$key_file"
EOF

  chmod +x "${BIN_DIR}/get-gateway-key.sh"
}

pick_shell_rc() {
  # returns "<rc_path>|<mode>", mode=posix|fish
  local shell_name
  shell_name="$(basename "${SHELL:-}")"
  case "$shell_name" in
  fish)
    echo "${HOME}/.config/fish/config.fish|fish"
    return
    ;;
  zsh)
    echo "${HOME}/.zshrc|posix"
    return
    ;;
  bash)
    if [[ -f "${HOME}/.bashrc" ]]; then
      echo "${HOME}/.bashrc|posix"
    else
      echo "${HOME}/.bash_profile|posix"
    fi
    return
    ;;
  esac

  if [[ -f "${HOME}/.zshrc" ]]; then
    echo "${HOME}/.zshrc|posix"
  elif [[ -f "${HOME}/.bashrc" ]]; then
    echo "${HOME}/.bashrc|posix"
  elif [[ -f "${HOME}/.bash_profile" ]]; then
    echo "${HOME}/.bash_profile|posix"
  elif [[ -f "${HOME}/.profile" ]]; then
    echo "${HOME}/.profile|posix"
  elif [[ -f "${HOME}/.config/fish/config.fish" ]]; then
    echo "${HOME}/.config/fish/config.fish|fish"
  else
    echo "${HOME}/.profile|posix"
  fi
}

ensure_path_persisted() {
  local picked rc rc_mode line
  picked="$(pick_shell_rc)"
  IFS='|' read -r rc rc_mode <<<"$picked"
  [[ -n "${rc_mode:-}" ]] || rc_mode="posix"

  mkdir -p "$(dirname "$rc")"
  touch "$rc"

  if [[ "$rc_mode" == "fish" ]]; then
    line='fish_add_path -a $HOME/.claude/bin'
  else
    line='export PATH="$HOME/.claude/bin:$PATH"'
  fi

  if ! grep -Fq "$line" "$rc"; then
    echo "" >>"$rc"
    echo "# Added by ${SCRIPT_NAME} (cc-key tool)" >>"$rc"
    echo "$line" >>"$rc"
  fi

  # Optional: prevent overrides that would bypass apiKeyHelper
  if [[ "$UNSET_OVERRIDES" == "1" ]]; then
    if [[ "$rc_mode" == "fish" ]]; then
      if ! grep -Fq 'set -q ANTHROPIC_API_KEY; and set -e ANTHROPIC_API_KEY' "$rc"; then
        echo 'set -q ANTHROPIC_API_KEY; and set -e ANTHROPIC_API_KEY' >>"$rc"
      fi
      if ! grep -Fq 'set -q ANTHROPIC_AUTH_TOKEN; and set -e ANTHROPIC_AUTH_TOKEN' "$rc"; then
        echo 'set -q ANTHROPIC_AUTH_TOKEN; and set -e ANTHROPIC_AUTH_TOKEN' >>"$rc"
      fi
    else
      if ! grep -Fq 'unset ANTHROPIC_API_KEY' "$rc"; then
        echo 'unset ANTHROPIC_API_KEY' >>"$rc"
      fi
      if ! grep -Fq 'unset ANTHROPIC_AUTH_TOKEN' "$rc"; then
        echo 'unset ANTHROPIC_AUTH_TOKEN' >>"$rc"
      fi
    fi
  fi
}

merge_claude_settings() {
  local target
  if [[ "$SCOPE" == "user" ]]; then
    target="${HOME_CLAUDE}/settings.json"
    mkdir -p "$HOME_CLAUDE"
  else
    mkdir -p ".claude"
    target=".claude/settings.json"
  fi

  local helper_path
  helper_path="${BIN_DIR}/get-gateway-key.sh"

  local py
  if have_cmd python3; then
    py="python3"
  elif have_cmd python; then
    py="python"
  else
    die "python3 is required to safely edit JSON settings"
  fi

  "$py" - <<PY
import json, os
target = os.path.expanduser(r"""$target""")
helper = os.path.expanduser(r"""$helper_path""")
base_url = r"""$BASE_URL"""
ttl = r"""$TTL_MS"""

data = {}
if os.path.exists(target):
    try:
        with open(target, "r", encoding="utf-8") as f:
            data = json.load(f) or {}
    except Exception:
        data = {}

# merge
data["apiKeyHelper"] = helper
env = data.get("env") or {}
env["ANTHROPIC_BASE_URL"] = base_url
env["CLAUDE_CODE_API_KEY_HELPER_TTL_MS"] = str(ttl)
data["env"] = env

os.makedirs(os.path.dirname(target) or ".", exist_ok=True)
with open(target, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\\n")

print(f"Wrote Claude settings: {target}")
PY
}

prompt_init_keys() {
  [[ "$NO_PROMPT" == "1" ]] && return 0

  IFS=',' read -r -a keys <<<"$INIT_KEYS"
  for name in "${keys[@]}"; do
    name="$(echo "$name" | tr -d ' \t\r\n')"
    [[ -n "$name" ]] || continue
    validate_key_name "$name" "init key name"
    local f="${KEY_DIR}/${name}.key"
    if [[ -f "$f" && -s "$f" ]]; then
      continue
    fi
    echo "Enter key for '${name}' (input hidden):"
    local key=""
    read -r -s key
    echo
    [[ -n "$key" ]] || die "Empty key for '$name' (use --no-prompt to skip)"
    printf "%s" "$key" >"$f"
    chmod 600 "$f"
  done
}

final_message() {
  cat <<EOF

✅ Installed:
  - Tool: ${BIN_DIR}/cc-key
  - apiKeyHelper: ${BIN_DIR}/get-gateway-key.sh
  - Keys dir: ${KEY_DIR}
  - Current key file: ${CURRENT_FILE}

Next:
  1) Open a NEW terminal OR run:
       export PATH="\$HOME/.claude/bin:\$PATH"
  2) Test:
       cc-key status
       claude /status

Switch key:
  cc-key list
  cc-key use <name>
  cc-key status
  cc-key show --reveal

Security note:
  'cc-key show --reveal' prints full key to terminal. Use carefully.

EOF
}

main() {
  parse_args "$@"
  ensure_dirs
  write_cc_key_tool
  write_api_key_helper
  ensure_path_persisted
  merge_claude_settings
  prompt_init_keys
  final_message
}

main "$@"

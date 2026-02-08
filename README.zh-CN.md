# cc-switch-key

[English](README.md) | [简体中文](README.zh-CN.md)

让 Claude Code 在**不反复改 `settings.json`** 的情况下，快速切换不同 API Key。

## 项目意图

`cc-switch-key` 主要解决这些真实场景：

- 通过网关/代理地址使用 Claude Code；
- 同时维护多套 Key（如 `default`、`cheap`、`premium`、`team-a`）；
- 希望按成本、额度、环境快速切换；
- 希望在 macOS/Linux/Windows 都能一键安装。

传统做法通常要手动改环境变量或反复编辑 Claude 配置。这个项目把流程标准化为：

1. 安装 `cc-key` 命令行工具（管理 key）；
2. 安装 `apiKeyHelper` 脚本（给 Claude Code 动态返回 key）；
3. 自动写入 Claude 配置（`apiKeyHelper`、`ANTHROPIC_BASE_URL`、TTL）。

完成后，切换只需：

```bash
cc-key use cheap
```

## 工作原理

安装器会在 `~/.claude`（Windows 为 `%USERPROFILE%\.claude`）生成：

- `bin/cc-key`（或 `cc-key.ps1` + `cc-key.cmd`）
- `bin/get-gateway-key.sh`（或 `get-gateway-key.ps1` + `.cmd`）
- `keys/<name>.key`
- `current-channel`
- `settings.json`（用户级）或 `./.claude/settings.json`（项目级）

Claude Code 每次请求会调用 `apiKeyHelper`，该 helper 读取 `current-channel`，找到对应 key 文件并仅输出 key 本身。

## 功能概览

- 一键安装脚本：
  - macOS/Linux：`install-cc-key-switch.sh`
  - Windows：`Install-cc-key-switch.ps1`
- 支持 `user/project` 两种配置作用域
- `cc-key` 全流程管理：
  - `list`、`status`、`use`、`show`、`add`、`remove`
- 可选清理环境变量覆盖（`--unset-overrides` / `-UnsetOverrides`）
- 更安全的 key 名约束（仅允许 `A-Z a-z 0-9 . _ -`）
- Shell 兼容增强：
  - zsh / bash / profile 回退
  - fish 配置支持（macOS/Linux 脚本）

## 环境要求

### macOS / Linux

- `bash`
- `python3`（或 `python`），用于安全地合并 `settings.json`

### Windows

- PowerShell（Windows PowerShell 或 PowerShell 7）
- 当前会话允许执行本安装命令

## 快速开始

### macOS / Linux

```bash
chmod +x install-cc-key-switch.sh
./install-cc-key-switch.sh --base-url https://gateway.example.com/anthropic
```

非交互示例：

```bash
./install-cc-key-switch.sh \
  --base-url https://gateway.example.com/anthropic \
  --scope user \
  --ttl-ms 1000 \
  --init-keys default,cheap,premium \
  --no-prompt \
  --unset-overrides
```

### Windows（PowerShell）

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
.\Install-cc-key-switch.ps1 -BaseUrl "https://gateway.example.com/anthropic"
```

非交互示例：

```powershell
.\Install-cc-key-switch.ps1 \
  -BaseUrl "https://gateway.example.com/anthropic" \
  -Scope user \
  -TtlMs 1000 \
  -InitKeys "default,cheap,premium" \
  -NoPrompt \
  -UnsetOverrides
```

## 安装后验证

```bash
cc-key status
cc-key list
claude /status
```

> Windows 如果当前终端里还找不到 `cc-key`，请重开终端。

## 日常使用

交互方式添加 key（隐藏输入）：

```bash
cc-key add premium
```

通过 stdin 添加（适合脚本/CI）：

```bash
echo "sk-ant-..." | cc-key add premium --stdin
```

切换当前 key：

```bash
cc-key use premium
```

查看当前 key（默认脱敏）：

```bash
cc-key status
```

显示完整 key（谨慎）：

```bash
cc-key show --reveal
```

删除非当前 key：

```bash
cc-key remove cheap
```

## 安装参数说明

### `install-cc-key-switch.sh`

- `--base-url <URL>`：必填
- `--ttl-ms <ms>`：`apiKeyHelper` 缓存 TTL（默认 `1000`）
- `--scope user|project`：写入用户级或当前项目级配置
- `--init-keys <a,b,c>`：初始化/提示录入的 key 名
- `--no-prompt`：仅安装，不提示录入 key
- `--unset-overrides`：在 shell 启动文件里追加覆盖变量清理

### `Install-cc-key-switch.ps1`

- `-BaseUrl <URL>`
- `-TtlMs <ms>`
- `-Scope user|project`
- `-InitKeys "a,b,c"`
- `-NoPrompt`
- `-UnsetOverrides`
- `-Help`

## Key 名规则

为了安全和文件映射一致性，key 名必须符合：

```text
^[A-Za-z0-9._-]+$
```

示例：

- 合法：`default`、`team-a`、`prod_01`、`tier.2`
- 非法：`../prod`、`my key`、`team/a`

## 安全说明

- Key 文件以明文存储在本机用户目录，请注意主机访问权限。
- `cc-key show` 默认脱敏；`--reveal` 会输出完整密钥。
- 建议启用 `--unset-overrides` / `-UnsetOverrides`，避免旧环境变量覆盖 helper。
- 不要把 `.claude/keys` 或任何本地 key 文件提交到 git。

## 常见问题排查

### 1）`cc-key: command not found`

- 新开一个终端；或手动导出 PATH：
  - macOS/Linux：`export PATH="$HOME/.claude/bin:$PATH"`
- Windows 安装器改的是用户 PATH，通常需重开终端生效。

### 2）切换后仍像在用旧 key

- 先看当前通道：`cc-key status`
- 检查 key 文件是否存在：`cc-key list`
- 检查是否被环境变量覆盖：
  - `ANTHROPIC_API_KEY`
  - `ANTHROPIC_AUTH_TOKEN`

### 3）`apiKeyHelper error: missing key file`

- `current-channel` 指向了不存在的 key 文件。
- 处理方式：
  - `cc-key use default` 切回已有 key
  - 或 `cc-key add <name>` 补齐缺失 key

### 4）提示 key 名非法

- 请将 key 名改为仅包含字母、数字、`.`、`_`、`-`。

## 卸载（手动）

1. 删除本地生成文件：
   - `~/.claude/bin/cc-key*`
   - `~/.claude/bin/get-gateway-key*`
   - `~/.claude/keys/`
   - `~/.claude/current-channel`
2. 清理 shell/profile 中安装器追加的 PATH 与 unset 行。
3. 如不再使用本方案，从 Claude `settings.json` 删除 `apiKeyHelper` 和相关 `env` 项。

---

如果你愿意，我还可以继续补一份 `docs/architecture.md`（含流程图）和团队 onboarding FAQ。

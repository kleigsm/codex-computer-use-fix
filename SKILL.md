---
name: codex-computer-use-fix
description: Fix Windows Codex Desktop Computer Use / Any App availability after Store updates, especially with custom API providers. Handles ASAR gate patching (Statsig + feature check), local plugin/runtime repair, config.toml restoration, and CODEX_ELECTRON env var setup.
---

# codex-computer-use-fix

## When to use

- Windows Codex Desktop 上 Computer Use / Any App / 电脑操控不可用
- 显示"Computer Use 插件不可用"
- 使用自定义 API provider（如 CC Switch + DeepSeek）后 Computer Use 按钮消失
- Codex Store 更新后 Computer Use 功能失效
- `native pipe unavailable` 或 `missing helper path` 错误
- 重启后又失效（config 被重置）

## Platform

**Windows only.** 需要 MSIX 安装的 Codex Desktop。不支持 macOS 或 CLI 版。

## Workflow

### Step 1: Diagnose

先跑诊断，确定是本地配置问题还是 ASAR 门控问题：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.codex\skills\codex-computer-use-fix\scripts\install-cu-local.ps1" -StrictVerifyOnly
```

检查 6 项：
1. Local marketplace computer-use 插件是否存在
2. `config.toml` 中 `[features] computer_use = true`
3. `[windows] sandbox = "unelevated"`
4. `[marketplaces.openai-bundled]` 配置
5. `CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE = 1`

### Step 2: Local Repair

如果诊断有 FAIL，先跑本地修复（不破坏安装，可在当前 Codex Desktop 会话中运行）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.codex\skills\codex-computer-use-fix\scripts\install-cu-local.ps1" -VerifyOnly
```

或直接用一键脚本：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.codex\skills\codex-computer-use-fix\scripts\fix-computer-use.ps1"
```

本地修复做了：
- 从 MSIX 安装包同步 bundled marketplace
- 设置 `CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE=1` 用户环境变量
- 写入 `[features] computer_use = true`
- 写入 `[windows] sandbox = "unelevated"`
- 配置 `[marketplaces.openai-bundled]` 指向本地 marketplace
- 启用 `computer-use@openai-bundled` 插件
- 验证 client import + helper transport

### Step 3: MSIX Repack (ASAR gate fix)

如果本地修复后 Computer Use 仍显示"不可用"，说明是 ASAR 层的门控问题。需从**外部 PowerShell** 运行：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\.codex\skills\codex-computer-use-fix\scripts\fix-computer-use.ps1" -Install -Launch -InstallPrerequisites
```

这会：
1. 复制 Codex 包布局 → 解包 `app.asar`
2. 找到并修补 `use-is-plugins-enabled-*.js`：
   - Statsig gate `1506311413` → `true`
   - Feature check `j({featureName:"computer_use"})` → `{enabled:true,isLoading:false}`
3. 找到并修补 `.vite/build/main-*.js`：
   - `CODEX_ELECTRON` features gate 展开为全 true
4. 重打包 ASAR → 更新完整性哈希 → 打包 MSIX → 签名 → 安装
5. 安装后自动恢复 `config.toml` 设置
6. 如果 `-Launch` → 启动 Codex

> **重要**：MSIX 重装会关闭当前 Codex Desktop。必须从外部 PowerShell 或 VS Code Codex 扩展运行，不能从被修复的 Codex Desktop 会话中运行。

## Important guards

- 任何写入 `config.toml` 的操作前都会创建带时间戳的备份
- ASAR 补丁使用**通用正则**（不硬编码 minified 变量名），适配不同 Codex 版本
- 如果当前版本找不到补丁目标，脚本记录 WARNING 后退出，不会损坏安装
- `CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE=1` 必须设置，否则主进程不会启用 Windows Computer Use

## Verification

修复成功标志：
- `install-cu-local.ps1 -StrictVerifyOnly` 返回 `verification ok`
- `client import ok` + `helper transport ok`
- Codex Desktop 重启后 Computer Use 按钮可见且可用

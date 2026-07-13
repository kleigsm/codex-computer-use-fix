# codex-computer-use-fix

修复 Windows Codex Desktop 更新后 **Computer Use（电脑操控 / Any App）** 不可用的问题。

专为使用自定义 API provider（如 CC Switch + DeepSeek）的 Windows 用户设计。

## 能修什么

| 问题 | 修复方式 |
|------|---------|
| Computer Use 插件显示"不可用" | MSIX 重打包，修补 ASAR 门控 |
| Computer Use 按钮不显示或灰色 | 同上 |
| Codex 更新后 Computer Use 消失 | 本地修复 + ASAR 修复 |
| `native pipe unavailable` | 本地 marketplace/插件同步 |
| 重启后 Computer Use 又失效 | `config.toml` + 环境变量修复 |

## 不能修什么

- macOS Codex（.app bundle，不是 MSIX）
- 非 MSIX 安装的 Codex（如 CLI 版）
- Fast Mode / 自定义模型 / 语言 / 插件 UI 等其他问题

## 安装

```powershell
git clone https://github.com/YOUR_USERNAME/codex-computer-use-fix.git "$env:USERPROFILE\.codex\skills\codex-computer-use-fix"
```

重启 Codex Desktop 加载 skill。

## 使用

安装后，让 AI 智能体使用 `codex-computer-use-fix` skill：

> 帮我用 codex-computer-use-fix 修复 Computer Use

### 手动运行

**本地修复**（不破坏安装，可在当前 Codex 里跑）：

```powershell
& "$env:USERPROFILE\.codex\skills\codex-computer-use-fix\scripts\fix-computer-use.ps1"
```

**MSIX 重打包**（需外部 PowerShell，会重装 Codex）：

```powershell
& "$env:USERPROFILE\.codex\skills\codex-computer-use-fix\scripts\fix-computer-use.ps1" -Install -Launch -InstallPrerequisites
```

## 文件说明

| 文件 | 用途 |
|------|------|
| `SKILL.md` | Agent skill 主说明 |
| `scripts/fix-computer-use.ps1` | 主入口：诊断 → 本地修 → MSIX 修 |
| `scripts/install-cu-local.ps1` | 本地修复：marketplace 同步 + config + env var |
| `scripts/patch-cu-asar.cjs` | ASAR 补丁：availability 门控 + main process features |
| `references/gate-analysis.md` | 26.623 vs 26.707 门控变迁分析 |

## 修复了什么

Codex 26.707 更新后，Computer Use 多了三层门控：

1. **Statsig 实验开关** `1506311413` — 自定义 provider 下永远返回 false
2. **Feature 检查** `featureName:"computer_use"` — 同上
3. **账户 Plan 检查** — 非 OpenAI 账户通不过

本 skill 修补 `app.asar` 内的 webview JS 文件，把这三层门控全部改为 `true`。

## 原理

简化的修复流程：

```
诊断 → 本地修（config + plugin）→ 还不行？→ MSIX 重打包（patch ASAR）
```

MSIX 重打包做了什么：
1. 复制 Codex 安装目录
2. 解包 `app.asar`
3. 找到并修补 `use-is-plugins-enabled-*.js`（可用性门控）
4. 找到并修补 `.vite/build/main-*.js`（主进程 features）
5. 重打包 ASAR → 更新完整性哈希 → 打包 MSIX → 签名 → 安装
6. 安装后自动恢复 `config.toml` 设置

## 许可证

MIT

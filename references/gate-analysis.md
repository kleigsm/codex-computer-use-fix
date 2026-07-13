# Computer Use Gate Analysis: 26.623 → 26.707

## What Changed

Codex 26.707 added two new ASAR-level gates on top of the existing config/env var gates that worked in 26.623.

### Gate Layers (26.707)

```
User clicks "Any App"
  ↓
Layer 1: Statsig Experiment Gate (NEW in 26.707)
  - Function: v(`1506311413`) → checks Statsig experiment status
  - Custom provider: always false (no connection to OpenAI Statsig)
  ↓
Layer 2: Feature Name Gate (EXISTED, made stricter)
  - Function: j({featureName:`computer_use`, hostId})
  - Custom provider: always false
  ↓
Layer 3: Account Plan Gate (NEW in 26.707)
  - Checks authMethod === "chatgpt", plan_type, beta_settings
  - Custom provider: authMethod is never "chatgpt"
  ↓
Layer 4: Platform Gate (EXISTED)
  - Must be Windows (platform === "win32")
  - ✅ Always passes on Windows
  ↓
Layer 5: Config Gate (EXISTED)
  - [features] computer_use = true in config.toml
  - ✅ Set by install-cu-local.ps1
  ↓
Layer 6: Env Var Gate (EXISTED)
  - CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE = 1
  - ✅ Set by install-cu-local.ps1
  ↓
Result: "available" or "unavailable"
```

### Gate File Locations (26.707)

| Gate | File |
|------|------|
| Statsig + Feature + Plan | `webview/assets/use-is-plugins-enabled-D8AJYG6G.js` |
| CODEX_ELECTRON env check | `.vite/build/main-CZpDUN17.js` |

### Patch Strategy

**Availability Gate** (`use-is-plugins-enabled-*.js`):
```javascript
// Before: s = v(`1506311413`), c = {featureName:`computer_use`,...}, l = j(c)
// After:  s = !0,            c = {featureName:`computer_use`,...}, l = {enabled:!0,isLoading:!1}
```

**Main Features Gate** (`.vite/build/main-*.js`):
```javascript
// Before: v = r===`win32` && n.CODEX_ELECTRON===`1` ? {...a, computerUse:!0} : a
// After:  v = r===`win32` ? {...a, ..., ...n.CODEX_ELECTRON===`1`?{computerUse:!0}:{} } : a
```

The availability patch handles layers 1-2. Layer 3 (account plan) is bypassed because `!r || ...` is always true when `authMethod !== "chatgpt"` (which is always the case for custom providers).

### Why Not Just Config?

In 26.623, setting `features.computer_use = true` + `CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE = 1` was sufficient because the ASAR code only checked these two values.

In 26.707, the ASAR code ALSO checks:
- Statsig experiment `1506311413` (requires OpenAI Statsig endpoint — unavailable on custom providers)
- Feature name availability (same issue)
- Account plan type (same issue)

These are hardcoded in the minified webview JavaScript and cannot be overridden by config or env vars alone. The only fix is to patch the ASAR.

### Future-Proofing

The patcher uses **generic regex patterns** without hardcoding minified variable names:

```regex
# Instead of: /v(`1506311413`)/
# We use:     /[A-Za-z_$][\w$]*(`1506311413`)/

# Instead of: /r===`win32`/
# We use:     /[A-Za-z_$][\w$]*===`win32`/
```

This way, even if Codex 26.8xx renames `v` to `x` or `r` to `t`, the regex still matches.

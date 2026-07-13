# Repository Instructions

## Scope

- These instructions apply to the entire repository.
- This project is Windows-specific. All MSIX/ASAR repair flows target Windows only.
- The goal is fixing Computer Use availability on Windows Codex Desktop, particularly for custom API providers.

## Before Editing

- Inspect the current branch and working tree before making changes.
- Keep changes small and focused.
- Test PowerShell scripts with `[scriptblock]::Create()`:
  ```powershell
  Get-ChildItem scripts -Filter *.ps1 | % { $null = [scriptblock]::Create((Get-Content -Raw $_.FullName)) }
  ```
- Test JavaScript with `node --check`:
  ```bash
  node --check scripts/patch-cu-asar.cjs
  ```

## Safety Boundaries

- Never commit secrets, API keys, tokens, or auth files.
- MSIX repair that stops/uninstalls/reinstalls Codex Desktop must be run from an external executor (external PowerShell or VS Code Codex extension), not from the Codex Desktop session being repaired.
- Desktop state target is `$env:USERPROFILE\.codex`. Do not set `CODEX_HOME`.
- Always backup `config.toml` before writing.

## Regex Patterns — Critical Rule

**Never hardcode minified variable names in regex patterns.**

WRONG: `/([A-Za-z_$][\w$]*)=i===`win32`/` — assumes variable is named `i`

RIGHT: `/([A-Za-z_$][\w$]*)=[A-Za-z_$][\w$]*===`win32`/` — matches any minified name

Codex's webpack minifier produces different variable names with each build. Hardcoding them guarantees the skill breaks on the next update.

## PowerShell Argument Passing — Critical Rule

**Never pass empty strings as positional arguments to Node.js scripts via `&`.**

PowerShell's `&` operator drops empty string arguments, shifting all subsequent positional arguments left.

WRONG: `@("file1.js", "", "file3.js")` — middle arg dropped

RIGHT: Use `__none__` sentinel: `@("file1.js", "__none__", "file3.js")`

Every Node.js patcher must use `hasFile()` to filter sentinel values:
```javascript
const hasFile = (f) => typeof f === 'string' && f !== '__none__' && fs.existsSync(f);
```

## Verification

- Run `fix-computer-use.ps1 -DryRun` on a real Codex installation.
- Verify `node --check` passes on all `.cjs` files.
- Verify all `.ps1` files parse without errors.

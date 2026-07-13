/**
 * patch-cu-asar.cjs — Computer Use ASAR gate patcher
 *
 * Patches two files in the extracted ASAR:
 * 1. webview/assets/use-is-plugins-enabled-*.js  — availability gate
 * 2. .vite/build/main-*.js                       — main process features gate
 *
 * Uses generic regex patterns (no hardcoded minified variable names)
 * and __none__ sentinel for missing targets.
 */

const fs = require('node:fs');
const path = require('node:path');

// ── Guards ──────────────────────────────────────────────────────────
const hasFile = (f) =>
  typeof f === 'string' && f.length > 0 && f !== '__none__' && fs.existsSync(f);

function read(file) {
  if (!file || file === '__none__') return '';
  try { return fs.readFileSync(file, 'utf8'); }
  catch (_) { return ''; }
}

function writeIfChanged(file, before, after) {
  if (after !== before) {
    fs.writeFileSync(file, after);
    return true;
  }
  return false;
}

// ── Targets from command line ───────────────────────────────────────
const availabilityFile = process.argv[2];   // use-is-plugins-enabled-*.js
const mainFeaturesFile = process.argv[3];   // .vite/build/main-*.js

let changed = false;

// ══════════════════════════════════════════════════════════════════════
// Patch 1: Computer Use availability gate
// ══════════════════════════════════════════════════════════════════════

function patchAvailability(file) {
  const before = read(file);
  if (!before) {
    process.stderr.write('skipped: availability file empty or not found\n');
    return;
  }
  if (!before.includes('featureName:') || !before.includes('computer_use')) {
    process.stderr.write('skipped: availability gate target not found in this Codex version\n');
    return;
  }

  let after = before;

  // (a) Statsig gate: =fn(`1506311413`) → =!0
  after = after.replace(/=[A-Za-z_$][\w$]*\(`1506311413`\)/, '=!0');

  // (b) Feature check: featureName:`computer_use`…;let v=fn(arg), →
  //                     featureName:`computer_use`…;let v={enabled:!0,isLoading:!1},
  after = after.replace(
    /(featureName:`computer_use`[^;]+;let )([A-Za-z_$][\w$]*)=[A-Za-z_$][\w$]*\([A-Za-z_$][\w$]*\),/,
    '$1$2={enabled:!0,isLoading:!1},'
  );

  if (after === before) {
    // Check if already patched
    if (/featureName:`computer_use`[^;]+;let [A-Za-z_$][\w$]*=\{enabled:!0,isLoading:!1\},/.test(before)) {
      process.stderr.write('skipped: availability gate already patched\n');
      return;
    }
    process.stderr.write('skipped: availability gate patch pattern not found in this version\n');
    return;
  }

  changed = writeIfChanged(file, before, after) || changed;
  process.stderr.write('patched: availability gate\n');
}

// ══════════════════════════════════════════════════════════════════════
// Patch 2: Main process CODEX_ELECTRON features gate
// ══════════════════════════════════════════════════════════════════════

function patchMainFeatures(file) {
  const before = read(file);
  if (!before) {
    process.stderr.write('skipped: main features file empty or not found\n');
    return;
  }
  if (!before.includes('CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE')) {
    process.stderr.write('skipped: CODEX_ELECTRON gate not found in main bundle\n');
    return;
  }

  // Already patched marker
  const patchedMarker = 'browserPane:!0,inAppBrowserUse:!0,inAppBrowserUseAllowed:!0,externalBrowserUse:!0,externalBrowserUseAllowed:!0';
  if (before.includes(patchedMarker)) {
    process.stderr.write('skipped: main features already patched\n');
    return;
  }

  // Generic pattern: v=V===`win32`&&W.CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE===`1`?{...X,computerUse:!0,computerUseNodeRepl:!0}:X
  // Replace with: v=V===`win32`?{...X,browserPane:!0,...,...W.CODEX_ELECTRON===`1`?{computerUse:!0,...}:{}}:X
  const envGateRe = /([A-Za-z_$][\w$]*)=([A-Za-z_$][\w$]*)===`win32`&&([A-Za-z_$][\w$]*)\.CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE===`1`\?\{\.\.\.([A-Za-z_$][\w$]*),computerUse:!0,computerUseNodeRepl:!0\}:\4/;

  let after = before.replace(
    envGateRe,
    '$1=$2===`win32`?{...$4,browserPane:!0,inAppBrowserUse:!0,inAppBrowserUseAllowed:!0,externalBrowserUse:!0,externalBrowserUseAllowed:!0,...$3.CODEX_ELECTRON_ENABLE_WINDOWS_COMPUTER_USE===`1`?{computerUse:!0,computerUseNodeRepl:!0}:{}}:$4'
  );

  // Fallback: patch the feature dispatch chain
  after = after.replace(
    /inAppBrowserUse:[A-Za-z_$][\w$]*\.inAppBrowserUse,inAppBrowserUseAllowed:[A-Za-z_$][\w$]*\.inAppBrowserUseAllowed,browserPane:[A-Za-z_$][\w$]*\.browserPane,externalBrowserUse:[A-Za-z_$][\w$]*\.externalBrowserUse,externalBrowserUseAllowed:[A-Za-z_$][\w$]*\.externalBrowserUseAllowed,computerUse:/,
    'inAppBrowserUse:!0,inAppBrowserUseAllowed:!0,browserPane:!0,externalBrowserUse:!0,externalBrowserUseAllowed:!0,computerUse:'
  );

  if (after === before) {
    process.stderr.write('skipped: main features patch pattern not found in this version\n');
    return;
  }

  changed = writeIfChanged(file, before, after) || changed;
  process.stderr.write('patched: main features gate\n');
}

// ══════════════════════════════════════════════════════════════════════
// Main
// ══════════════════════════════════════════════════════════════════════

if (hasFile(availabilityFile)) {
  patchAvailability(availabilityFile);
} else {
  process.stderr.write('skipped: no availability target provided\n');
}

if (hasFile(mainFeaturesFile)) {
  patchMainFeatures(mainFeaturesFile);
} else {
  process.stderr.write('skipped: no main features target provided\n');
}

process.stdout.write(changed ? 'patched' : 'already-patched');
process.exit(0);

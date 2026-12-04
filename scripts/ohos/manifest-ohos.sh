#!/bin/bash
# manifest-ohos.sh - inject permissions / background modes into the project's
# ohos/entry/src/main/module.json5 (idempotent). (macOS port of manifest-ohos.ps1)
#
# Why scripted: `flutter create --platforms ohos` regenerates a bare template,
# and a fresh checkout must reach a buildable state without manual DevEco edits.
#
# Permissions (P0): INTERNET (network stack), KEEP_BACKGROUND_RUNNING
# (audio_service long-running task). Ability: backgroundModes ["audioPlayback"].

set -euo pipefail

ScriptDir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ProjectRoot="${XYM_PROJECT_ROOT:-$(cd "$ScriptDir/../.." && pwd)}"
if [ -n "${XIANYU_OHOS_MIRROR:-}" ]; then ProjectRoot="$XIANYU_OHOS_MIRROR"; fi
if [ $# -ge 1 ]; then ProjectRoot="$1"; fi

modFile="$ProjectRoot/ohos/entry/src/main/module.json5"
if [ ! -f "$modFile" ]; then
    echo "module.json5 missing: $modFile (run build-ohos.sh once to create ohos/)" >&2
    exit 1
fi

python3 - "$modFile" <<'PYEOF'
import re, sys

p = sys.argv[1]
mod = open(p, encoding='utf-8').read()

if 'ohos.permission.INTERNET' not in mod:
    if '"requestPermissions"' in mod:
        print('WARN: module.json5 has requestPermissions but lacks INTERNET; add manually')
    elif re.search(r'"module"\s*:\s*\{', mod):
        inject = '$0\n    "requestPermissions": [\n      { "name": "ohos.permission.INTERNET" },\n      { "name": "ohos.permission.KEEP_BACKGROUND_RUNNING" } \n    ],'
        mod = re.sub(r'"module"\s*:\s*\{', inject, mod, count=1)
        print('added requestPermissions: INTERNET + KEEP_BACKGROUND_RUNNING')
elif 'KEEP_BACKGROUND_RUNNING' not in mod:
    mod = re.sub(r'("ohos\.permission\.INTERNET"\s*\})',
                 r'\1,\n      { "name": "ohos.permission.KEEP_BACKGROUND_RUNNING" }', mod, count=1)
    print('added KEEP_BACKGROUND_RUNNING (long-running task, required by audio_service)')

if 'backgroundModes' not in mod:
    new = re.sub(r'("abilities"\s*:\s*\[\s*\{)',
                 r'\1\n      "backgroundModes": ["audioPlayback"],', mod, count=1)
    if new != mod:
        mod = new
        print('added backgroundModes: [audioPlayback]')
    else:
        print('WARN: abilities anchor not found; add "backgroundModes": ["audioPlayback"] manually')

open(p, 'w', encoding='utf-8').write(mod)
print('manifest patch done.')
PYEOF

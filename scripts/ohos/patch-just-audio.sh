#!/bin/bash
# patch-just-audio.sh - make just_audio ohos plugin compile against local SDK (API 26 d.ts)
#
# The plugin's MediaSource wrapper predates API 26 additions to
# media.MediaSource. The installed DevEco SDK declares three extra members
# (setTrackSelectionFilter / setRetrieveKey / getTrackSelectionFilter, since
# 26.0.1), so the class no longer satisfies the interface and CompileArkTS
# fails. Stubs are inert: the player never calls them on this code path.
#
# Idempotent: POC-PATCH marker; re-running is a no-op. Re-runs after pub
# cache re-fetch. Patches every fluttertpc_just_audio-* checkout found.
#
# Mirrors patch-embedding.sh approach; wired into build-ohos.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck disable=SC1091
source "$SCRIPT_DIR/env-ohos.sh"

PUB_ROOT="${PUB_CACHE:-$PROJECT_ROOT/.tools/pub-cache}"
PUB_ROOT="${PUB_ROOT/#\~/$HOME}"

shopt -s nullglob
patched=0
for cacheDir in "$PUB_ROOT"/git/fluttertpc_just_audio-*; do
    [ -d "$cacheDir" ] || continue
    for src in "$cacheDir"/just_audio/ohos/src/main/ets/components/plugin/MediaSource.ets; do
        [ -f "$src" ] || continue
        if grep -q 'POC-PATCH' "$src"; then
            echo "already patched: $src"
            patched=$((patched + 1))
            continue
        fi
        python3 - "$src" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding='utf-8') as f:
    txt = f.read()

anchor = """  getID(): string {
    return this.ID;
  }
"""
if anchor not in txt:
    raise SystemExit("just_audio MediaSource: getID anchor not found")

inject = """
  // POC-PATCH: local SDK d.ts (API 26) adds these interface members; the
  // plugin predates them. Stubs only satisfy the ArkTS compiler.
  setTrackSelectionFilter(filter: media.TrackSelectionFilter): void {
    Log.d("MediaSource", "setTrackSelectionFilter - empty implement")
  }

  setRetrieveKey(key: string): void {
    Log.d("MediaSource", "setRetrieveKey - empty implement")
  }

  getTrackSelectionFilter(): media.TrackSelectionFilter | undefined {
    Log.d("MediaSource", "getTrackSelectionFilter - empty implement")
    return undefined;
  }
"""
with open(path, 'w', encoding='utf-8') as f:
    f.write(txt.replace(anchor, anchor + inject, 1))
print("patched:", path)
PY
        patched=$((patched + 1))
    done
done

if [ "$patched" -eq 0 ]; then
    echo "fluttertpc_just_audio not found in pub cache ($PUB_ROOT) - skip patch"
fi
echo "just_audio patch done."

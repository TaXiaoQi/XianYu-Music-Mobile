#!/bin/bash
# patch-embedding.sh - make Flutter-OH embedding HAR compile against local SDK (API 22)
# (macOS port of patch-embedding.ps1)
#
# The embedding shipped with Flutter-OH 3.41.10-ohos-1.0.1 targets API 24/26
# symbols (CompetitionStrategy, autoFillManager.* types/methods) that are absent
# from the installed DevEco SDK d.ts. All call sites are runtime-guarded by
# sdkApiVersion checks, so these patches only satisfy the ArkTS compiler and
# stay dormant on older devices.
#
# Idempotent: files carry a "POC-PATCH" marker; re-running is a no-op.
# Re-run after oh_modules is rebuilt (ohpm reinstall).

set -euo pipefail

ScriptDir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ProjectRoot="${XYM_PROJECT_ROOT:-$(cd "$ScriptDir/../.." && pwd)}"
if [ -n "${XIANYU_OHOS_MIRROR:-}" ]; then ProjectRoot="$XIANYU_OHOS_MIRROR"; fi
if [ $# -ge 1 ]; then ProjectRoot="$1"; fi

pkgDir=$(find "$ProjectRoot/ohos/oh_modules/.ohpm" -maxdepth 1 -type d -name '@ohos+flutter_ohos@*' 2>/dev/null | head -1)
if [ -z "$pkgDir" ]; then
    echo 'flutter_ohos package not installed yet - skip patch'
    exit 0
fi
Embedding="$pkgDir/oh_modules/@ohos/flutter_ohos/src/main/ets"

python3 - "$Embedding" <<'PYEOF'
import os, sys

emb = sys.argv[1]

def patch(path, mutate):
    if not os.path.exists(path):
        raise SystemExit(f"patch target missing: {path}")
    txt = open(path, encoding='utf-8').read()
    if 'POC-PATCH' in txt:
        print(f"already patched: {os.path.basename(path)}")
        return
    open(path, 'w', encoding='utf-8').write(mutate(txt))
    print(f"patched: {path}")

# ---- 1. EmbeddingNodeController.ets: local CompetitionStrategy enum (API24 symbol) ----
node_ctrl = os.path.join(emb, 'embedding/ohos/EmbeddingNodeController.ets')
anchor1 = "import { DVModel, DVModelChildren, DynamicView } from '../../view/DynamicView/dynamicView';"
inject1 = """

// POC-PATCH: local SDK (API 22) lacks the API24 CompetitionStrategy enum.
// Call sites runtime-check postInputEventWithStrategy via typeof and fall
// back to postInputEvent below API 24, so this value is never used there.
enum CompetitionStrategy {
  DEFAULT = 0,
}
"""
def mutate1(txt):
    if anchor1 not in txt:
        raise SystemExit('EmbeddingNodeController: anchor not found')
    return txt.replace(anchor1, anchor1 + inject1)
patch(node_ctrl, mutate1)

# ---- 2. OhosAutoFillHelper.ets: shim API26 autoFillManager symbols ----
auto_fill = os.path.join(emb, 'plugin/editing/OhosAutoFillHelper.ets')
pairs = [
    # interface field type
    ('autoFillType: autoFillManager.AutoFillType;', 'autoFillType: number;'),
    # toSdkAutoFillType
    ("""private static toSdkAutoFillType(value: number): autoFillManager.AutoFillType {
    return value as autoFillManager.AutoFillType;
  }""",
     """private static toSdkAutoFillType(value: number): number {
    return value;
  }"""),
    # toManagerViewData signature + return
    ('private static toManagerViewData(viewData: OhosViewData): autoFillManager.ViewData {',
     'private static toManagerViewData(viewData: OhosViewData): AutoFillManagerViewData {'),
    ('return managerViewData as autoFillManager.ViewData;', 'return managerViewData;'),
    # parseFillResult signature
    ('static parseFillResult(viewData: autoFillManager.ViewData): Map<number, string> {',
     'static parseFillResult(viewData: AutoFillManagerViewData): Map<number, string> {'),
    # fillRequest literal
    ("""triggerType: AUTOFILL_TRIGGER_AUTO_REQUEST as autoFillManager.AutoFillTriggerType,
    } as autoFillManager.FillRequest;""",
     """triggerType: AUTOFILL_TRIGGER_AUTO_REQUEST,
    } as FillRequestShim;"""),
    # callback literal
    ('const callback: autoFillManager.AutoFillCallback = {',
     'const callback: AutoFillCallbackShim = {'),
    ('onSuccess: (filledViewData: autoFillManager.ViewData): void => {',
     'onSuccess: (filledViewData: AutoFillManagerViewData): void => {'),
    ('onFailure: (result: autoFillManager.FillFailureResult): void => {',
     'onFailure: (result: FillFailureResultShim): void => {'),
    # dynamic invoke: requestAutoFill absent from API22 d.ts
    ('autoFillManager.requestAutoFill(uiContext, fillRequest, callback);',
     '(autoFillManager as ESObject).requestAutoFill(uiContext, fillRequest, callback);'),
    # saveRequest literal
    ('const saveRequest: autoFillManager.SaveRequest = {',
     'const saveRequest: SaveRequestShim = {'),
    # dynamic invoke: 3-arg requestAutoSave is API24+ signature
    ('autoFillManager.requestAutoSave(uiContext, saveRequest, napiCallback);',
     '(autoFillManager as ESObject).requestAutoSave(uiContext, saveRequest, napiCallback);'),
]
anchor2 = """interface AutoFillCustomData {
  data: Record<string, string>;
}"""
shims = """

// POC-PATCH: local SDK (API 22) lacks API26 autoFillManager types. Runtime
// guards (sdkApiVersion < AUTOFILL_SUPPORT_API) keep these paths dormant;
// shims only satisfy the ArkTS compiler.
interface FillRequestShim {
  type: number;
  viewData: AutoFillManagerViewData;
  customData: AutoFillCustomData;
  isPopup: boolean;
  triggerType: number;
}
interface FillFailureResultShim {
  errCode: number;
}
interface AutoFillCallbackShim {
  onSuccess: (filledViewData: AutoFillManagerViewData) => void;
  onFailure: (result: FillFailureResultShim) => void;
}
interface SaveRequestShim {
  viewData: AutoFillManagerViewData;
}
"""
def mutate2(txt):
    for old, new in pairs:
        if old not in txt:
            raise SystemExit(f"OhosAutoFillHelper: snippet not found: {old[:60]}")
        txt = txt.replace(old, new)
    if anchor2 not in txt:
        raise SystemExit('OhosAutoFillHelper: shim anchor not found')
    return txt.replace(anchor2, anchor2 + shims)
patch(auto_fill, mutate2)

print('embedding patch done.')
PYEOF

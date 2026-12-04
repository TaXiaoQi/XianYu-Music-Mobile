# env-ohos.sh - switch current shell session to the Flutter-OH toolchain
# (does not touch global PATH; the official Flutter stays untouched)
# Usage: source scripts/ohos/env-ohos.sh   (macOS port of env-ohos.ps1)
#
# Optional env overrides:
#   FLUTTER_OHOS_HOME   Flutter-OH install dir  (default: workspace .tools/flutter-ohos-344)
#   DEVECO_SDK_HOME     DevEco SDK root        (default: /Applications/DevEco-Studio.app/Contents/sdk)
#   PUB_CACHE_OVERRIDE  Pub cache dir          (default: workspace .tools/pub-cache)

# Flutter-OH 定位：FLUTTER_OHOS_HOME → 仓库旁 .tools/flutter-ohos-344 → .tools/flutter-ohos
XYM_PROJECT_ROOT="${XYM_PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
XYM_TOOLS="${XYM_TOOLS:-$(cd "$XYM_PROJECT_ROOT/.." && pwd)/.tools}"

if [ -z "${FLUTTER_OHOS_HOME:-}" ]; then
    for cand in "$XYM_TOOLS/flutter-ohos-344" "$XYM_TOOLS/flutter-ohos"; do
        if [ -x "$cand/bin/flutter" ]; then FLUTTER_OHOS_HOME="$cand"; break; fi
    done
fi
if [ -z "${FLUTTER_OHOS_HOME:-}" ] || [ ! -x "$FLUTTER_OHOS_HOME/bin/flutter" ]; then
    echo "[ohos] Flutter-OH not found: ${FLUTTER_OHOS_HOME:-unset} (set FLUTTER_OHOS_HOME after install)" >&2
    return 1 2>/dev/null || exit 1
fi
export PATH="$FLUTTER_OHOS_HOME/bin:$PATH"
XYM_FLUTTER_OHOS="$FLUTTER_OHOS_HOME"   # consumed by build-ohos.sh (dart fallback path)

# CN mirrors (pub + engine artifacts). pub.dev is the default on this machine;
# override with PUB_HOSTED_URL_OVERRIDE to force the CN mirror.
export PUB_HOSTED_URL="${PUB_HOSTED_URL_OVERRIDE:-${PUB_HOSTED_URL:-https://pub.dev}}"
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"

# pub cache pinned to the workspace .tools (same volume as the project: the
# flutter-hvigor-plugin computes plugin srcPath via path.relative; a cache on
# another volume yields an absolute srcPath and hvigor fails with
# "The srcPath is not a relative path")
export PUB_CACHE="${PUB_CACHE_OVERRIDE:-$XYM_TOOLS/pub-cache}"

# DevEco SDK root (contains default/openharmony/native/llvm/... on macOS)
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-/Applications/DevEco-Studio.app/Contents/sdk}"

# Java：PackageHap 阶段的签名/打包工具要调 java，系统未装 JRE 时用 DevEco 自带 JBR
if [ -z "${JAVA_HOME:-}" ]; then
    JBR_HOME="$DEVECO_SDK_HOME/../jbr/Contents/Home"
    if [ -x "$JBR_HOME/bin/java" ]; then
        export JAVA_HOME="$JBR_HOME"
        export PATH="$JAVA_HOME/bin:$PATH"
    fi
fi

# hvigorw must be on PATH (flutter_tools ohos 插件直接按名字调用；Windows 装完
# DevEco 自动在 PATH，mac 需手动补 DevEco 自带的 hvigor bin)
HVIGOR_BIN="$DEVECO_SDK_HOME/../tools/hvigor/bin"
if [ -d "$HVIGOR_BIN" ]; then
    export PATH="$HVIGOR_BIN:$PATH"
elif [ -d "/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin" ]; then
    export PATH="/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:$PATH"
fi

echo "[ohos] Flutter-OH: $FLUTTER_OHOS_HOME"
echo "[ohos] DEVECO_SDK_HOME: $DEVECO_SDK_HOME"

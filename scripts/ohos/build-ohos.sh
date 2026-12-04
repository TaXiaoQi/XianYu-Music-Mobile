#!/bin/bash
# build-ohos.sh - HarmonyOS build entry: toolchain -> ohos HAP, all automated.
# (macOS port of build-ohos.ps1 — in-place build; the legacy Windows mirror mode
#  is intentionally not ported: it existed for path-with-spaces workarounds.)
#
# Usage:
#   ./scripts/ohos/build-ohos.sh                    # build RELEASE HAP (archives to releases/ohos)
#   ./scripts/ohos/build-ohos.sh --run              # flutter run (foreground; daily testing)
#   ./scripts/ohos/build-ohos.sh --run -d 127.0.0.1:5555
#   ./scripts/ohos/build-ohos.sh --skip-rust        # reuse existing .so
#   ./scripts/ohos/build-ohos.sh --codegen          # force FRB regeneration
#   ./scripts/ohos/build-ohos.sh --app-pack         # HAP + signed .app for AppGallery
#
# Extra args after the flags are passed through to flutter verbatim
# (e.g. --release/--profile/--debug, -d <device>, --dart-define=...).

set -uo pipefail

Run=0; SkipRust=0; Codegen=0; AppPack=0; Abi=""; Device=""
FlutterArgs=()
while [ $# -gt 0 ]; do
    case "$1" in
        --run) Run=1; shift;;
        --skip-rust) SkipRust=1; shift;;
        --codegen) Codegen=1; shift;;
        --app-pack) AppPack=1; shift;;
        --abi) Abi="$2"; shift 2;;
        --device) Device="$2"; shift 2;;
        -d) Device="$2"; FlutterArgs+=("-d" "$2"); shift 2;;
        --*) FlutterArgs+=("$1"); shift;;
        *) FlutterArgs+=("$1"); shift;;
    esac
done
# -d already appended; keep Device var for ABI probe logging
[ -n "$Device" ] && true

ScriptDir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ProjectRoot="$(cd "$ScriptDir/../.." && pwd)"
export XYM_PROJECT_ROOT="$ProjectRoot"
MirrorDir="${XIANYU_OHOS_MIRROR:-$ProjectRoot}"   # kept for build-rust-ohos.sh parity; == ProjectRoot here

# ---- 1. session -> Flutter-OH toolchain ----
# shellcheck source=env-ohos.sh
source "$ScriptDir/env-ohos.sh" || exit 1

source "$ScriptDir/pub-state.sh"

cleanup() { exit_ohos_pub_state "$ProjectRoot" 1 >/dev/null 2>&1 || true; }
trap cleanup EXIT INT

# ---- 2. version sync (version.ts -> pubspec / account_api) ----
# official flutter's dart first, Flutter-OH cache dart fallback
DartOfficial="$HOME/flutter/bin/dart"
DartOhos="$FLUTTER_OHOS_HOME/bin/cache/dart-sdk/bin/dart"
DartBin="$DartOfficial"
[ -x "$DartOfficial" ] || DartBin="$DartOhos"
[ -x "$DartBin" ] || DartBin="dart"
echo "[ohos] sync version (version.ts -> pubspec/account_api) ..."
# dart run builds native-assets hooks for the host target; the compiled
# hook.dill binds to the dart kernel version, and .dart_tool/hooks_runner is
# shared across several dart SDKs on this machine — version mismatch reports
# "Can't load Kernel binary: Invalid kernel binary format version".
# Stamp by dart version; clear the cache on mismatch (hook compile is seconds).
hooksRunner="$ProjectRoot/.dart_tool/hooks_runner"
hooksStamp="$hooksRunner/.xy-dart-version"
dartVersion="$("$DartBin" --version 2>&1 | head -1)"
if [ ! -f "$hooksStamp" ] || [ "$(cat "$hooksStamp" 2>/dev/null)" != "$dartVersion" ]; then
    echo '[ohos] dart SDK changed -> rebuild native-assets hooks cache'
    rm -rf "$hooksRunner"
    mkdir -p "$hooksRunner"
    printf '%s\n' "$dartVersion" > "$hooksStamp"
fi
(cd "$ProjectRoot" && "$DartBin" run tool/sync_version.dart) || { echo "sync_version failed" >&2; exit 1; }

# ---- 3. FRB codegen (optional) ----
if [ "$Codegen" = "1" ]; then
    echo "[ohos] FRB codegen ..."
    export PATH="$HOME/.cargo/bin:$PATH"
    codegenExe="$HOME/.cargo/bin/flutter_rust_bridge_codegen"
    command -v flutter_rust_bridge_codegen >/dev/null && codegenExe="flutter_rust_bridge_codegen"
    if [ -f "$DEVECO_SDK_HOME/default/openharmony/native/llvm/bin/libclang.dylib" ]; then
        export LIBCLANG_PATH="$DEVECO_SDK_HOME/default/openharmony/native/llvm/bin"
    fi
    (cd "$ProjectRoot" && "$codegenExe" generate \
        --rust-root "$ProjectRoot/rust" \
        --rust-output "$ProjectRoot/rust/src/frb_generated.rs") || { echo "FRB codegen failed" >&2; exit 1; }
fi

# ---- 4. ohos dependency state (overrides + lock) -> pub get ----
enter_ohos_pub_state "$ProjectRoot" "$ScriptDir" || exit 1
# from here on, the EXIT trap releases the mutex (keep-state model)

cd "$ProjectRoot" || exit 1

# create/repair the ohos template: trigger on the entry module profile
# (a bare ohos/ existence check is not enough - partial trees from an
# interrupted bootstrap would skip create and leave the template broken)
if [ ! -f "$ProjectRoot/ohos/entry/build-profile.json5" ]; then
    echo '[ohos] flutter create --platforms ohos (first run) ...'
    flutter create --platforms ohos --project-name xianyu_music_mobile . || { echo "flutter create failed" >&2; exit 1; }
fi

# build-profile.json5 canonical rewrite every run (signingConfigs preserved):
# useNormalizedOHMUrl: tencent_kit's @tencent/qq-open-sdk is a BYTECODE har and
# hvigor refuses it without normalized OHM urls (00306046). DevEco 6 / hvigor
# schema requires buildOption INSIDE the product object.
# signingConfigs source: main project ohos/build-profile.json5 (DevEco
# "Automatically generate signature" writes machine-wide material in
# ~/.ohos/config bound to com.xianyumusic.app), else the file's own current value.
python3 - "$ProjectRoot/ohos/build-profile.json5" <<'PYEOF'
import os, re, sys

p = sys.argv[1]
sign = '[]'
if os.path.isfile(p):
    content = open(p, encoding='utf-8').read()
    m = re.search(r'"signingConfigs"\s*:\s*(\[[^\]]*\])', content)
    if m:
        sign = m.group(1).strip()
        print('[ohos] signingConfigs imported from existing build-profile')
canonical = """// 签名材料（证书/profile/p12 与加密密码）仅存本机 ~/.ohos/config，不入库。
// 本地恢复：node scripts/ohos/ohos-sign-password.mjs <ohos配置目录> <password>
// 生成 encryptedHex 后按 DevEco signingConfigs 结构回填本文件（本地副本）。
{
  "app": {
    "signingConfigs": SIGNING,
    "products": [
      {
        "name": "default",
        "signingConfig": "default",
        "compatibleSdkVersion": "5.1.0(18)",
        "runtimeOS": "HarmonyOS",
        "buildOption": {
          "strictMode": {
            "useNormalizedOHMUrl": true
          }
        }
      }
    ],
    "buildModeSet": [
      {
        "name": "debug"
      },
      {
        "name": "profile"
      },
      {
        "name": "release"
      }
    ]
  },
  "modules": [
    {
      "name": "entry",
      "srcPath": "./entry",
      "targets": [
        {
          "name": "default",
          "applyToProducts": [
            "default"
          ]
        }
      ]
    }
  ]
}
""".replace('SIGNING', sign)
import os
existing = open(p, encoding='utf-8').read() if os.path.isfile(p) else ''
if existing.strip() != canonical.strip():
    open(p, 'w', encoding='utf-8').write(canonical)
    print(f"[ohos] build-profile.json5 canonicalized (signingConfigs: {sign[:40]}...)")
PYEOF

echo '[ohos] flutter pub get ...'
flutter pub get || { echo "pub get failed" >&2; exit 1; }

# NOTE: no manual `ohpm install` here - outside hvigor it only PRUNES the
# materialized oh_modules without reinstalling. oh_modules is materialized by
# hvigor during `flutter build hap`; if the embedding package is (re)installed
# unpatched, attempt 1 fails and the retry below patches + rebuilds.
"$ScriptDir/patch-embedding.sh" "$ProjectRoot"
# just_audio 插件源码在 pub cache（非 ohpm 物化），这里补一次即可；
# pub 换 checkout 哈希后主流程会重新命中补丁
"$ScriptDir/patch-just-audio.sh" "$ProjectRoot"
"$ScriptDir/manifest-ohos.sh" "$ProjectRoot"

# ---- 5. target ABI ----
# explicit --abi wins; otherwise probe the connected device's ABI list
# (emulator = x86_64, phones = arm64). Falls back to arm64 when no device.
hdcBin="$DEVECO_SDK_HOME/default/openharmony/toolchains/hdc"
targetAbi="$Abi"
if [ -z "$targetAbi" ]; then
    abilist=""
    [ -f "$hdcBin" ] && abilist=$("$hdcBin" shell param get const.product.cpu.abilist 2>/dev/null | head -1)
    case "$abilist" in
        *x86_64*) targetAbi='x64';;
        *) targetAbi='arm64';;
    esac
    echo "[ohos] target ABI (auto-detected): $targetAbi"
else
    echo "[ohos] target ABI (explicit): $targetAbi"
fi

# ---- 6. rust .so ----
# 模拟器 so（x86_64，~16MB）按需物化：仅 --run（模拟器调试）或 --abi x64 才
# 构建复制，真机构建不再往 ohos/entry/libs 塞 x86_64 —— 否则 hvigor 会把
# entry/libs 下的 x86_64 原样收进 arm64 发布包（实测 32.8MB vs 27.8MB）。
if [ "$SkipRust" = "0" ]; then
    rustArgs=""
    if [ "$Run" = "1" ] || [ "$targetAbi" = "x64" ]; then rustArgs="--emu"; fi
    # shellcheck disable=SC2086
    "$ScriptDir/build-rust-ohos.sh" $rustArgs || { echo "rust build failed" >&2; exit 1; }
fi

# ---- 7. build / run ----
# 打包前剔除对侧架构的 rust so（arm64 发布时清掉模拟器 x86_64 调试残留）
if [ "$Run" = "0" ] && [ "$targetAbi" = "arm64" ]; then
    staleEmuLibs="$ProjectRoot/ohos/entry/libs/x86_64"
    if [ -d "$staleEmuLibs" ]; then
        rm -rf "$staleEmuLibs"
        echo "[ohos] removed emulator rust libs from pack: $staleEmuLibs"
    fi
fi

run_flutter() {
    flutter "$@"
}

if [ "$Run" = "1" ]; then
    runArgs=(run)
    [ -n "$Device" ] && runArgs+=(-d "$Device")
    [ ${#FlutterArgs[@]} -gt 0 ] && runArgs+=("${FlutterArgs[@]}")
    echo "[ohos] flutter ${runArgs[*]}"
    if ! flutter "${runArgs[@]}"; then
        # Two-stage logic: DevEco opening the project (or any ohpm
        # re-materialization) swaps the embedding package to an unpatched
        # instance, which fails attempt 1. Patch (now-materialized) oh_modules
        # and retry once. A SUCCESSFUL run stays alive, so nonzero exit here
        # means a build failure, not an app exit.
        echo '[ohos] flutter run attempt 1 failed - patch embedding and retry ...'
        "$ScriptDir/patch-embedding.sh" "$ProjectRoot"
        flutter "${runArgs[@]}" || { echo "flutter run failed" >&2; exit 1; }
    fi
else
    buildArgs=(build hap)
    # honor an explicit mode flag; default --release (archives are release-only)
    hasModeFlag=0
    for a in "${FlutterArgs[@]:-}"; do
        case "$a" in --release|--profile|--debug) hasModeFlag=1;; esac
    done
    [ "$hasModeFlag" = "0" ] && buildArgs+=(--release)
    if [ "$targetAbi" = "x64" ]; then buildArgs+=(--target-platform ohos-x64)
    else buildArgs+=(--target-platform ohos-arm64); fi
    [ ${#FlutterArgs[@]} -gt 0 ] && buildArgs+=("${FlutterArgs[@]}")
    echo "[ohos] flutter ${buildArgs[*]} ..."
    if ! flutter "${buildArgs[@]}"; then
        # First build on a fresh tree fails by design: the embedding HAR and
        # plugin deps are only materialized DURING the build. oh_modules is
        # materialized now - patch and retry once.
        echo '[ohos] attempt 1 failed - patch embedding (now materialized) and retry ...'
        "$ScriptDir/patch-embedding.sh" "$ProjectRoot"
        flutter "${buildArgs[@]}" || { echo "build hap failed" >&2; exit 1; }
    fi

    find "$ProjectRoot/build" -name '*.hap' -type f 2>/dev/null | while read -r h; do
        echo "  HAP: $h  ($(du -m "$h" | cut -f1) MB)"
    done

    # ---- archive to releases/ohos (parity with the Android release flow) ----
    # Naming: 弦予音乐v<version>-Mobile-<arch>.hap (version from version.ts).
    # Explicit --debug builds are NOT archived - debug testing runs via --run.
    buildMode='release'
    for a in "${FlutterArgs[@]:-}"; do
        case "$a" in
            --release) buildMode='release';;
            --profile) buildMode='profile';;
            --debug) buildMode='debug';;
        esac
    done
    appVersion='0.0.0'
    verLine=$(grep -o "APP_VERSION\s*=\s*'[^']*'" "$ProjectRoot/version.ts" 2>/dev/null | head -1)
    [ -n "$verLine" ] && appVersion=$(printf '%s' "$verLine" | sed "s/.*'\(.*\)'.*/\1/")
    relDir="$ProjectRoot/releases/ohos"
    case "$targetAbi" in
        x64) archSuffix='x86';;
        *) archSuffix='arm64';;
    esac
    # 归档前防呆：HAP 混入对侧架构 so 说明打包时 entry/libs 未清干净。
    # 坏包禁止进 releases，报错并指引修复，而不是静默归档。
    python3 - "$ProjectRoot/build" <<'PYEOF'
import glob, sys, zipfile

bad = []
for h in glob.glob(sys.argv[1] + '/**/*.hap', recursive=True):
    try:
        with zipfile.ZipFile(h) as z:
            abis = {n.split('/')[1] for n in z.namelist()
                    if n.startswith(('libs/x86_64/', 'libs/arm64-v8a/'))}
        if len(abis) > 1:
            bad.append((h, '+'.join(sorted(abis))))
    except Exception as e:
        print(f"WARN: zip probe failed for {h}: {e}")
for h, abis in bad:
    raise SystemExit(f"HAP {h} 混入多 ABI so（{abis}）：先删 ohos/entry/libs 下对侧架构目录再打包")
PYEOF
    [ $? -ne 0 ] && { echo "HAP ABI 校验未通过" >&2; exit 1; }

    # hvigor FlutterTask 的目标平台：缺省会编译全部 ohos 目标并在 entry/libs
    # 重新物化 x86_64，.app 体积翻倍——assembleApp 必须显式传
    case "$targetAbi" in
        x64) tpHvigor='ohos-x64';;
        *) tpHvigor='ohos-arm64';;
    esac
    if [ "$buildMode" != "debug" ]; then
        mkdir -p "$relDir"
        find "$ProjectRoot/build" -name '*.hap' -type f 2>/dev/null | while read -r h; do
            dst="$relDir/弦予音乐v${appVersion}-Mobile-${archSuffix}.hap"
            cp -f "$h" "$dst"
            echo "  archived: $dst"
        done
    fi
    if [ "$AppPack" = "1" ]; then
        # flutter build hap 只出 HAP（真机安装/调试）；上架 AppGallery 需要
        # .app（App Pack，一个或多个 HAP + pack.info）。assembleApp 是工程级任务
        # （hvigor 根节点，勿带 --mode module）。
        (cd "$ProjectRoot/ohos" || exit 1
        HVIGORW="./hvigorw"
        [ -x "$HVIGORW" ] || HVIGORW="hvigorw"
        echo "[ohos] $HVIGORW assembleApp (buildMode=$buildMode, TARGET_PLATFORM=$tpHvigor) ..."
        if ! "$HVIGORW" assembleApp -p product=default -p buildMode="$buildMode" -p TARGET_PLATFORM="$tpHvigor"; then
            # hvigor 每次启动的 ohpm install 会重物化 @ohos/flutter_ohos 实例冲掉
            # patch-embedding 补丁，ArkTS 编译报 AutoFill/CompetitionStrategy 缺失
            # - 与 hap 构建同款两段式：patch 后重试一次。
            echo '[ohos] assembleApp attempt 1 failed - patch embedding and retry ...'
            "$ScriptDir/patch-embedding.sh" "$ProjectRoot"
            "$HVIGORW" assembleApp -p product=default -p buildMode="$buildMode" -p TARGET_PLATFORM="$tpHvigor" || {
                echo "assembleApp failed" >&2; exit 1; }
        fi
        find "$ProjectRoot/ohos/build/outputs" -name '*signed.app' -type f 2>/dev/null | while read -r a; do
            echo "  APP: $a  ($(du -m "$a" | cut -f1) MB)"
            if [ "$buildMode" != "debug" ]; then
                dst="$relDir/弦予音乐v${appVersion}-Mobile.app"
                cp -f "$a" "$dst"
                echo "  archived: $dst"
            fi
        done)
    fi
fi

echo ""
echo "== ohos build done =="

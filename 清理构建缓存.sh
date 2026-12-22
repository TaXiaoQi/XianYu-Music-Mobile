#!/usr/bin/env bash
# ============================================================
#   弦予音乐移动端 · 一键清理脚本（Linux/macOS）
#   Windows 同功能脚本：清理构建缓存.bat
#   用法：
#     bash 清理构建缓存.sh            # 列出并确认后清理
#     bash 清理构建缓存.sh --yes      # 跳过确认，直接清理
#     bash 清理构建缓存.sh --dry-run  # 只列出将清理的内容
#   覆盖范围：
#     Flutter/Dart（build、.dart_tool、coverage、生成清单、根目录日志）
#     Rust（rust/target、rust/core/target、插件宿主 target）
#     Android（.gradle、build、app/build、.kotlin、.cxx、jniLibs、插件注册文件）
#     HarmonyOS（build、entry/build、.hvigor、.cxx、oh_modules、entry/libs、
#               rawfile/flutter_assets、third_party 内 ohos 构建与依赖缓存）
#     iOS（Pods、.symlinks、build、Frameworks、Flutter/ephemeral 及生成文件）
#   永远不碰：lib/、test/、rust/src、rust/core/src、third_party 源码、
#     releases/、.git、android/cmake-3.22.1*（local.properties 引用的工具链）、
#     android/local.properties、android/key.properties、签名文件、
#     ohos/.sign、ohos/build-profile.json5、ios/Podfile.lock、rust/.cargo/（本地配置）
# ============================================================
set -u
shopt -s nullglob

cd "$(dirname "$0")" || exit 1
ROOT="$(pwd)"

ASSUME_YES=0
DRY_RUN=0
usage() {
  sed -n '2,22p' "$0" | sed 's/^# \{0,2\}//'
}
for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=1 ;;
    --dry-run|-n) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
  esac
done

size_of() {
  if [ -e "$1" ]; then du -sh "$1" 2>/dev/null | cut -f1; else echo "-"; fi
}

ITEMS=()
add() { # add <path> <description>
  local p="$1" desc="$2"
  [ -e "$p" ] && ITEMS+=("$p|$desc")
}

# ---- Flutter / Dart ----
add "$ROOT/build" "Flutter 构建输出"
add "$ROOT/.dart_tool" "Dart 工具缓存（package_config / build hooks）"
add "$ROOT/coverage" "测试覆盖率输出"
add "$ROOT/.flutter-plugins-dependencies" "Flutter 插件自动生成清单"
for f in "$ROOT"/flutter_*.log "$ROOT/analyze_out.txt"; do
  add "$f" "根目录日志 / 静态分析输出"
done

# ---- Rust（薄壳 + core 子模块 + 插件宿主）----
add "$ROOT/rust/target" "Rust 构建缓存（移动端薄壳）"
add "$ROOT/rust/core/target" "Rust 构建缓存（core 子模块）"
add "$ROOT/rust/core/xy-plugin-host/target" "Rust 构建缓存（插件宿主）"

# ---- Android ----
add "$ROOT/android/.gradle" "Gradle 项目缓存"
add "$ROOT/android/build" "Android 根工程构建产物"
add "$ROOT/android/app/build" "Android app 构建产物"
add "$ROOT/android/.kotlin" "Kotlin daemon 会话缓存"
add "$ROOT/android/.cxx" "Android NDK/CMake 缓存"
add "$ROOT/android/app/.cxx" "Android app NDK/CMake 缓存"
add "$ROOT/android/app/src/main/jniLibs" "Android 自动生成的原生库（.so）"
add "$ROOT/android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java" \
  "Flutter 自动生成的插件注册文件"

# ---- HarmonyOS ----
add "$ROOT/ohos/build" "鸿蒙根工程构建产物"
add "$ROOT/ohos/entry/build" "鸿蒙 entry 构建产物"
add "$ROOT/ohos/.hvigor" "hvigor 缓存"
add "$ROOT/ohos/.cxx" "鸿蒙 NDK/CMake 缓存"
add "$ROOT/ohos/entry/.cxx" "鸿蒙 entry NDK/CMake 缓存"
add "$ROOT/ohos/oh_modules" "ohpm 依赖物化目录"
add "$ROOT/ohos/entry/oh_modules" "ohpm 依赖物化目录（entry）"
add "$ROOT/ohos/entry/libs" "鸿蒙自动生成的原生库（.so）"
add "$ROOT/ohos/entry/src/main/resources/rawfile/flutter_assets" "鸿蒙 entry 的 Flutter 资源产物"
for d in "$ROOT"/third_party/*/ohos/build "$ROOT"/third_party/*/ohos/oh_modules \
         "$ROOT"/third_party/*/oh_modules "$ROOT"/third_party/*/.dart_tool \
         "$ROOT"/third_party/*/example/.dart_tool "$ROOT"/third_party/*/example/build \
         "$ROOT"/third_party/*/build; do
  add "$d" "third_party 构建 / 依赖缓存"
done

# ---- iOS（macOS 上才会存在）----
for rel in ios/Pods ios/.symlinks ios/build ios/Frameworks ios/Flutter/ephemeral \
           ios/Flutter/Generated.xcconfig ios/Flutter/flutter_export_environment.sh \
           ios/Flutter/App.framework ios/Flutter/Flutter.framework ios/Flutter/flutter_assets \
           ios/Runner/GeneratedPluginRegistrant.h ios/Runner/GeneratedPluginRegistrant.m; do
  add "$ROOT/$rel" "iOS 构建 / 自动生成产物"
done

# ---- 日志目录 ----
add "$ROOT/logs" "运行日志目录"

echo "============================================"
echo "  弦予音乐移动端 · 一键清理"
echo "  项目目录：$ROOT"
echo "============================================"
echo

if [ ${#ITEMS[@]} -eq 0 ]; then
  echo "没有发现可清理的内容，环境已是干净状态。"
  exit 0
fi

echo "将清理以下内容："
echo
for item in "${ITEMS[@]}"; do
  path="${item%%|*}"; desc="${item#*|}"
  printf "  · %-8s %s  (%s)\n" "$(size_of "$path")" "$desc" "${path#$ROOT/}"
done
echo
echo "保留不动：lib/、test/、rust/src、rust/core/src、third_party 源码、releases/、.git、"
echo "          android/cmake-3.22.1*（工具链）、local.properties、key.properties、签名文件、"
echo "          ohos/.sign、ios/Podfile.lock、rust/.cargo/（本地配置）"
echo

if [ "$DRY_RUN" -eq 1 ]; then
  echo "（--dry-run：仅列出，不执行删除）"
  exit 0
fi

if [ "$ASSUME_YES" -ne 1 ]; then
  printf "确认清理？[y/N] "
  read -r answer
  case "$answer" in
    y|Y|yes|YES) ;;
    *) echo "已取消。"; exit 0 ;;
  esac
  echo
fi

STEP=0
TOTAL=${#ITEMS[@]}
FAILED=0
for item in "${ITEMS[@]}"; do
  STEP=$((STEP + 1))
  path="${item%%|*}"; desc="${item#*|}"
  echo "[$STEP/$TOTAL] 清理：$desc  (${path#$ROOT/})"
  rm -rf -- "$path" 2>/dev/null
  if [ -e "$path" ]; then
    echo "      [警告] 未能完全删除（可能被运行中的构建/IDE 占用），请关闭后重试"
    FAILED=$((FAILED + 1))
  fi
done

echo
echo "============================================"
if [ "$FAILED" -gt 0 ]; then
  echo "  清理完成，但有 $FAILED 项未能完全删除（见上方警告）。"
else
  echo "  清理完成！"
fi
echo "  重新构建："
echo "    flutter pub get && flutter run / flutter build apk"
echo "    （Rust 由 scripts/gradle-rust-hook 自动重编）"
echo "============================================"

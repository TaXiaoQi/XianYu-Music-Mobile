#!/usr/bin/env bash
# ============================================================
#   弦予音乐移动端 · 一键清理脚本（Linux/macOS）
#   Windows 同功能脚本：清理构建缓存.bat
#   说明：
#     - 永远不碰 rust/（源码）、releases/（历史安装包）、.git
#     - cargo clean 等价于删 rust/target，直接删目录更快
# ============================================================
set -u

cd "$(dirname "$0")" || exit 1
ROOT="$(pwd)"

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=1 ;;
    -h|--help)
      sed -n '2,9p' "$0" | sed 's/^# \{0,2\}//'
      exit 0
      ;;
  esac
done

size_of() {
  if [ -e "$1" ]; then du -sh "$1" 2>/dev/null | cut -f1; else echo "-"; fi
}

echo "============================================"
echo "  弦予音乐移动端 · 一键清理"
echo "  项目目录：$ROOT"
echo "============================================"
echo

ITEMS=()
[ -d "$ROOT/build" ]       && ITEMS+=("$ROOT/build|Flutter 构建输出")
[ -d "$ROOT/.dart_tool" ]  && ITEMS+=("$ROOT/.dart_tool|Dart 工具缓存")
[ -d "$ROOT/rust/target" ] && ITEMS+=("$ROOT/rust/target|Rust 构建缓存（cargo target）")
[ -d "$ROOT/android/.gradle" ] && ITEMS+=("$ROOT/android/.gradle|Gradle 项目缓存")
[ -d "$ROOT/ohos/build" ]  && ITEMS+=("$ROOT/ohos/build|鸿蒙构建中间产物")
[ -d "$ROOT/ohos/entry/build" ] && ITEMS+=("$ROOT/ohos/entry/build|鸿蒙 entry 构建产物")
[ -d "$ROOT/ohos/.hvigor" ] && ITEMS+=("$ROOT/ohos/.hvigor|hvigor 缓存")
[ -d "$ROOT/logs" ]        && ITEMS+=("$ROOT/logs|运行日志")

if [ ${#ITEMS[@]} -eq 0 ]; then
  echo "没有发现可清理的内容，环境已是干净状态。"
  exit 0
fi

echo "将清理以下内容："
echo
for item in "${ITEMS[@]}"; do
  path="${item%%|*}"; desc="${item#*|}"
  printf "  · %-14s %s\n" "$(size_of "$path")" "$desc"
done
echo
echo "保留不动：rust/ 源码、lib/、releases/、.git"
echo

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
for item in "${ITEMS[@]}"; do
  STEP=$((STEP + 1))
  path="${item%%|*}"; desc="${item#*|}"
  echo "[$STEP/$TOTAL] 清理：$desc"
  rm -rf "$path"
  echo "      完成"
done

echo
echo "============================================"
echo "  清理完成！重新构建："
echo "    flutter run / flutter build apk"
echo "    （Rust 由 scripts/gradle-rust-hook 自动重编）"
echo "============================================"

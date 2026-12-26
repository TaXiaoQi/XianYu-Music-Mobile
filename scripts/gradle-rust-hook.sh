#!/usr/bin/env bash
# Rust 自动编译钩子（POSIX / Linux / macOS 版，与 gradle-rust-hook.ps1 逻辑一致）。
# 由 android/app/build.gradle.kts 的 rustHook 任务在非 Windows 平台调用：
# flutter run / flutter build / gradle 构建时自动检测并编译 Rust（绑定 + .so）。
#
# 退出码：0 = 无需处理或构建成功；3 = 绑定内容已变更（release 构建当轮生效，
#         debug 需重跑一次）；绑定逐字节不变（纯 Rust 逻辑变更）时返回 0 直接放行。
#         其他 = 失败（Gradle 任务报错）。
# XIANMU_SKIP_RUST=1 可完全跳过（直接复用工程中已有 .so 产物）。
#
# 与 ps1 的差异：仅去掉了 Windows 专属的路径规避（D:\ascii-env、UNC 长路径、
# LLVM 的 Program Files 固定安装位），NDK/LLVM 在 POSIX 下走常规检测。

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# cargo target 目录：CARGO_TARGET_DIR（全机共享编译缓存）优先，未设时回退 rust\target
TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/rust/target}"

[ "${XIANMU_SKIP_RUST:-0}" = "1" ] && exit 0

# XIANMU_RUST_LIVE=1：由 bin/flutter 包装器在终端前台前置调用时开启——cargo/
# codegen 输出直出终端（Rust 编译进度条实时可见），不再重定向到
# build/rust-hook.log；gradle rustHook 内部调用保持重定向行为不变。
LIVE=0
[ "${XIANMU_RUST_LIVE:-0}" = "1" ] && LIVE=1

SO_FILE="$ROOT/android/app/src/main/jniLibs/arm64-v8a/libxianyu_core.so"
BINDINGS="$ROOT/lib/src/rust/frb_generated.dart"
# 全部 Rust crate 源码（rust/src 为主 crate；rust/core/src 为核心引擎 crate，
# 漏掉会导致 core 改动后 .so 判定「新鲜」而跳过重编译）
RUST_SRC_DIRS=("$ROOT/rust/src" "$ROOT/rust/core/src")
HOOK_LOG="$ROOT/build/rust-hook.log"
mkdir -p "$(dirname "$HOOK_LOG")"

log() { printf '%s\n' "$*" >&2; }

# ---- 新鲜度检测：目标产物缺失，或任何 rust 源/配置文件比产物新则需重建 ----
RUST_FILESChanged() { # $1 = 参照文件；存在比其新的 .rs 源文件时返回 0
  local ref="$1"
  [ ! -e "$ref" ] && return 0
  local d
  for d in "${RUST_SRC_DIRS[@]}"; do
    [ -n "$(find "$d" -type f -name '*.rs' ! -name 'frb_generated.rs' -newer "$ref" -print -quit 2>/dev/null)" ] && return 0
  done
  return 1
}

needSo=1
if [ -e "$SO_FILE" ]; then
  needSo=0
  RUST_FILESChanged "$SO_FILE" && needSo=1
  for cfg in "$ROOT/rust/Cargo.toml" "$ROOT/rust/Cargo.lock" "$ROOT/flutter_rust_bridge.yaml"; do
    [ -e "$cfg" ] && [ "$cfg" -nt "$SO_FILE" ] && needSo=1
  done
fi

needCodegen=1
if [ -e "$BINDINGS" ]; then
  needCodegen=0
  RUST_FILESChanged "$BINDINGS" && needCodegen=1
fi

if [ "$needSo" -eq 0 ] && [ "$needCodegen" -eq 0 ]; then exit 0; fi

log "[rust-hook] Building Rust..."

# ---- 工具链定位 ----
CARGO_BIN="${CARGO_HOME:-$HOME/.cargo}/bin"
if [ ! -d "$CARGO_BIN" ]; then
  cargoPath="$(command -v cargo 2>/dev/null || true)"
  [ -n "$cargoPath" ] && CARGO_BIN="$(dirname "$cargoPath")"
fi
case ":$PATH:" in
  *":$CARGO_BIN:"*) ;;
  *) export PATH="$CARGO_BIN:$PATH" ;;
esac

# ANDROID_HOME：优先环境变量，其次 Linux/macOS 默认 SDK 位置
if [ -z "${ANDROID_HOME:-}" ]; then
  for cand in "$HOME/Android/Sdk" "$HOME/Library/Android/sdk"; do
    if [ -d "$cand" ]; then ANDROID_HOME="$cand"; break; fi
  done
fi
export ANDROID_HOME="${ANDROID_HOME:-}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"

# NDK：取 SDK 下 ndk/ 目录中版本号最新的一个
if [ -n "$ANDROID_HOME" ] && [ -d "$ANDROID_HOME/ndk" ]; then
  ndkVer="$(ls -1 "$ANDROID_HOME/ndk" 2>/dev/null | sort -V | tail -n1)"
  if [ -n "$ndkVer" ]; then
    export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/$ndkVer"
    export ANDROID_NDK_ROOT="$ANDROID_HOME/ndk/$ndkVer"
  fi
fi

# libclang（rquickjs-sys 0.12+ 的 bindgen 依赖）：macOS Homebrew / Debian 系
# 常见位置自动探测，已显式设置 LIBCLANG_PATH 时不覆盖
if [ -z "${LIBCLANG_PATH:-}" ]; then
  for cand in /opt/homebrew/opt/llvm/lib /usr/local/opt/llvm/lib /usr/lib/llvm-*/lib; do
    for f in "$cand"/libclang.*; do
      if [ -e "$f" ]; then export LIBCLANG_PATH="$cand"; break 2; fi
    done
  done
fi

if [ "$needCodegen" -eq 1 ]; then
  log "[rust-hook] Generating Dart bindings..."
  # 先快照现有 Dart 绑定内容：codegen 产出是确定性的，Rust 逻辑变更（未动
  # API）时产物逐字节不变 → debug 构建无需中断（与 ps1 版逻辑一致）。
  DART_GEN_DIR="$ROOT/lib/src/rust"
  hashDartBindings() {
    local sum
    if command -v sha256sum >/dev/null 2>&1; then sum="sha256sum"; else sum="shasum -a 256"; fi
    find "$DART_GEN_DIR" -type f -name '*.dart' -print0 2>/dev/null | sort -z | xargs -0 $sum 2>/dev/null
  }
  beforeHash="$(hashDartBindings)"
  codegen="$CARGO_BIN/flutter_rust_bridge_codegen"
  [ -x "$codegen" ] || codegen="$(command -v flutter_rust_bridge_codegen)" || codegen="flutter_rust_bridge_codegen"
  if [ "$LIVE" -eq 1 ]; then
    if ! (cd "$ROOT" && "$codegen" generate \
          --rust-root "$ROOT/rust" --rust-output "$ROOT/rust/src/frb_generated.rs"); then
      log "[rust-hook] Codegen failed"
      exit 1
    fi
  else
    if ! (cd "$ROOT" && "$codegen" generate \
          --rust-root "$ROOT/rust" --rust-output "$ROOT/rust/src/frb_generated.rs" \
          >"$HOOK_LOG" 2>&1); then
      tail -n 20 "$HOOK_LOG" >&2
      log "[rust-hook] Codegen failed"
      exit 1
    fi
  fi
  # codegen 产出与现有绑定内容相同时不重写文件 → mtime 不更新 →
  # 下次仍判定 needCodegen → debug 构建死循环退出码 3。强制刷新
  # mtime 保证与 rust 源的新旧比较必然收敛（与 ps1 版一致）。
  [ -f "$BINDINGS" ] && touch "$BINDINGS"
  # 对比 codegen 前后绑定内容（哈希含文件路径，新增/删除/改名也能检出）。
  afterHash="$(hashDartBindings)"
  bindingsChanged=0
  [ "$beforeHash" != "$afterHash" ] && bindingsChanged=1
fi

if [ "$needSo" -eq 1 ]; then
  log "[rust-hook] Compiling .so..."
  if [ "$LIVE" -eq 1 ]; then
    if ! (cd "$ROOT/rust" && cargo ndk -t arm64-v8a build --release); then
      log "[rust-hook] cargo ndk build failed"
      exit 1
    fi
  else
    if ! (cd "$ROOT/rust" && cargo ndk -t arm64-v8a build --release >"$HOOK_LOG" 2>&1); then
      tail -n 30 "$HOOK_LOG" >&2
      log "[rust-hook] cargo ndk build failed"
      exit 1
    fi
  fi
  mkdir -p "$ROOT/android/app/src/main/jniLibs/arm64-v8a"
  cp -f "$TARGET_DIR/aarch64-linux-android/release/libxianyu_core.so" \
        "$ROOT/android/app/src/main/jniLibs/arm64-v8a/"
  # 与 ps1 一致：清掉 jniLibs 下除目标 .so 外的其他 so（防历史产物混入打包）
  find "$ROOT/android/app/src/main/jniLibs" -type f -name '*.so' \
       ! -path '*/arm64-v8a/libxianyu_core.so' -delete 2>/dev/null || true
fi

if [ "$needCodegen" -eq 1 ] && [ "${bindingsChanged:-0}" -eq 1 ]; then
  log "[rust-hook] Rust API bindings regenerated. Please re-run flutter run."
  exit 3
fi
[ "$needCodegen" -eq 1 ] && log "[rust-hook] Bindings unchanged (Rust logic-only change); continuing."
[ "$needSo" -eq 1 ] && log "[rust-hook] .so updated successfully"
exit 0

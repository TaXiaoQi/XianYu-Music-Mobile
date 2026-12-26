#!/bin/bash
# build-rust-ohos.sh - cross-compile libxianyu_core.so for OpenHarmony/HarmonyOS NEXT
# (macOS port of build-rust-ohos.ps1)
#
# Targets: aarch64-unknown-linux-ohos (real device, default) + x86_64-unknown-linux-ohos
#          (emulator; opt-in via --emu)
# Rust Tier 2 targets, distributed by rustup.
# Toolchain source: HarmonyOS SDK shipped with DevEco Studio (native/llvm + native/sysroot)
#
# Usage:
#   ./scripts/ohos/build-rust-ohos.sh                     # device arch, auto-detect SDK
#   ./scripts/ohos/build-rust-ohos.sh --emu               # device + emulator archs
#   ./scripts/ohos/build-rust-ohos.sh --archs aarch64     # explicit arch list
#   ./scripts/ohos/build-rust-ohos.sh --sdk-root <dir>    # SDK dir containing native/llvm/bin/clang
#   ./scripts/ohos/build-rust-ohos.sh --rust-dir <dir>    # xianyu_core crate dir (default: <proj>/rust)
#
# Artifacts:
#   ${CARGO_TARGET_DIR:-<rust>/target}/<target>/release/libxianyu_core.so
#   auto-copied to ohos/entry/libs/{arm64-v8a[,x86_64]}/ when ohos/entry exists

set -uo pipefail

ScriptDir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ProjectRoot="${XYM_PROJECT_ROOT:-$(cd "$ScriptDir/../.." && pwd)}"
MirrorDir="${XIANYU_OHOS_MIRROR:-$ProjectRoot}"

Archs=""
SdkRoot=""
RustDir=""
Emu=0
while [ $# -gt 0 ]; do
    case "$1" in
        --emu) Emu=1; shift;;
        --archs) Archs="$2"; shift 2;;
        --sdk-root) SdkRoot="$2"; shift 2;;
        --rust-dir) RustDir="$2"; shift 2;;
        *) echo "[ohos-rust] unknown arg: $1" >&2; exit 2;;
    esac
done
if [ -z "$Archs" ]; then
    if [ "$Emu" = 1 ]; then Archs="aarch64 x86_64"; else Archs="aarch64"; fi
fi
if [ -z "$RustDir" ] && [ -n "${XIANYU_RUST_DIR:-}" ]; then RustDir="$XIANYU_RUST_DIR"; fi
[ -z "$RustDir" ] && RustDir="$ProjectRoot/rust"
if [ ! -f "$RustDir/Cargo.toml" ]; then echo "[ohos-rust] xianyu_core crate not found: $RustDir" >&2; exit 1; fi

# ---- 1. cargo / rustup ----
export PATH="$HOME/.cargo/bin:$PATH"
command -v cargo >/dev/null || { echo '[ohos-rust] cargo not found - install Rust toolchain first' >&2; exit 1; }
command -v rustup >/dev/null || { echo '[ohos-rust] rustup not found' >&2; exit 1; }

# ---- 2. locate OHOS SDK (native/llvm/bin/clang) ----
find_sdk_root() {
    local root="$1"
    [ -n "$root" ] || return 1
    [ -d "$root" ] || return 1
    for c in "$root/native/llvm/bin/clang" "$root/default/openharmony/native/llvm/bin/clang"; do
        if [ -f "$c" ]; then dirname "$(dirname "$(dirname "$c")")"; return 0; fi
    done
    local hit
    hit=$(find "$root" -maxdepth 5 -name clang -path "*native/llvm/bin*" 2>/dev/null | head -1)
    if [ -n "$hit" ]; then dirname "$(dirname "$(dirname "$hit")")"; return 0; fi
    return 1
}

NativeRoot=""
for cand in "$SdkRoot" "${DEVECO_SDK_HOME:-}" "${HOS_SDK_HOME:-}" "${OHOS_SDK_HOME:-}" "${OHOS_BASE_SDK_HOME:-}" \
            "/Applications/DevEco-Studio.app/Contents/sdk" "$HOME/Library/Huawei/Sdk"; do
    NativeRoot="$(find_sdk_root "$cand" 2>/dev/null || true)" && [ -n "$NativeRoot" ] && break
done
if [ -z "$NativeRoot" ]; then
    echo "[ohos-rust] HarmonyOS SDK not found (native/llvm/bin/clang). Install DevEco Studio first or pass --sdk-root." >&2
    exit 1
fi
Clang="$NativeRoot/llvm/bin/clang"
Clangpp="$NativeRoot/llvm/bin/clang++"
LlvmAr="$NativeRoot/llvm/bin/llvm-ar"
LlvmRan="$NativeRoot/llvm/bin/llvm-ranlib"
Sysroot="$NativeRoot/sysroot"
echo "[ohos-rust] SDK native: $NativeRoot"
[ -d "$Sysroot" ] || { echo "[ohos-rust] sysroot not found: $Sysroot" >&2; exit 1; }

# bindgen (rquickjs needs libclang): SDK-bundled, fallback to Homebrew LLVM
# (mac SDK layout: libclang.dylib lives in llvm/lib, unlike Windows llvm/bin)
if [ -f "$NativeRoot/llvm/lib/libclang.dylib" ]; then
    export LIBCLANG_PATH="$NativeRoot/llvm/lib"
elif [ -f "$NativeRoot/llvm/bin/libclang.dylib" ]; then
    export LIBCLANG_PATH="$NativeRoot/llvm/bin"
elif [ -f "/opt/homebrew/opt/llvm/lib/libclang.dylib" ]; then
    export LIBCLANG_PATH="/opt/homebrew/opt/llvm/lib"
elif [ -f "/usr/local/opt/llvm/lib/libclang.dylib" ]; then
    export LIBCLANG_PATH="/usr/local/opt/llvm/lib"
else
    echo "[ohos-rust] libclang.dylib not found: rquickjs(bindgen) may fail. Consider: brew install llvm" >&2
fi

# 16 KB page size 对齐：显式钉死 LOAD 段 16KB 对齐，对 4KB 内核设备完全兼容。
# RUSTFLAGS 已设置时追加而非覆盖。
alignFlag="-C link-arg=-Wl,-z,max-page-size=16384"
case "${RUSTFLAGS:-}" in
    *max-page-size*) ;;
    "") export RUSTFLAGS="$alignFlag";;
    *) export RUSTFLAGS="$RUSTFLAGS $alignFlag";;
esac

# ---- 3. per-arch build ----
# linker wrapper dir must be space-free (cargo passes it through cc chains)
XYM_TOOLS="${XYM_TOOLS:-$(cd "$ProjectRoot/.." && pwd)/.tools}"
ToolchainDir="${XIANYU_OHOS_TOOLCHAIN:-$XYM_TOOLS/ohos-toolchain}"
mkdir -p "$ToolchainDir"

failed=""
for arch in $Archs; do
    case "$arch" in
        aarch64) Target='aarch64-unknown-linux-ohos'; ClangTarget='aarch64-linux-ohos'; CargoEnvT='aarch64_unknown_linux_ohos'; Libs='arm64-v8a';;
        x86_64)  Target='x86_64-unknown-linux-ohos';  ClangTarget='x86_64-linux-ohos';  CargoEnvT='x86_64_unknown_linux_ohos';  Libs='x86_64';;
        *) echo "[ohos-rust] unknown arch: $arch (valid: aarch64, x86_64)" >&2; exit 2;;
    esac
    echo ""
    echo "== building $Target =="

    if ! rustup target list --installed 2>/dev/null | grep -qx "$Target"; then
        echo "installing rust target: $Target"
        rustup target add "$Target" || { echo "[ohos-rust] rustup target add $Target failed" >&2; failed="$failed $Target"; continue; }
    fi

    # linker / CC wrappers (clang needs --target/--sysroot)
    LinkerCmd="$ToolchainDir/$Target-clang"
    LinkerxxCmd="$ToolchainDir/$Target-clang++"
    cat > "$LinkerCmd" <<EOF
#!/bin/sh
exec "$Clang" --target=$ClangTarget --sysroot="$Sysroot" -D__MUSL__ "\$@"
EOF
    cat > "$LinkerxxCmd" <<EOF
#!/bin/sh
exec "$Clangpp" --target=$ClangTarget --sysroot="$Sysroot" -D__MUSL__ "\$@"
EOF
    chmod +x "$LinkerCmd" "$LinkerxxCmd"

    export CargoEnvTU=$(printf '%s' "$CargoEnvT" | tr '[:lower:]' '[:upper:]')
    export CARGO_TARGET_${CargoEnvTU}_LINKER="$LinkerCmd"
    export CC_$CargoEnvT="$LinkerCmd"
    export CXX_$CargoEnvT="$LinkerxxCmd"
    [ -f "$LlvmAr" ] && export AR_$CargoEnvT="$LlvmAr"
    [ -f "$LlvmRan" ] && export RANLIB_$CargoEnvT="$LlvmRan"

    bindgenArgs="--sysroot=$Sysroot -D__MUSL__ -I$Sysroot/usr/include"
    export BINDGEN_EXTRA_CLANG_ARGS="$bindgenArgs"
    export BINDGEN_EXTRA_CLANG_ARGS_$CargoEnvT="$bindgenArgs"

    echo "cargo build --release --target $Target"
    if ! cargo build --release --target "$Target" --manifest-path "$RustDir/Cargo.toml"; then
        echo "[ohos-rust] build FAILED for $Target"
        failed="$failed $Target"
        continue
    fi

    # CARGO_TARGET_DIR（全机共享编译缓存）优先，未设时回退 <rust>/target
    TargetDir="${CARGO_TARGET_DIR:-$RustDir/target}"
    So="$TargetDir/$Target/release/libxianyu_core.so"
    [ -f "$So" ] || { echo "[ohos-rust] artifact missing: $So" >&2; failed="$failed $Target"; continue; }
    SoSize=$(du -m "$So" | cut -f1)
    echo "artifact: $So  (${SoSize} MB)"

    DestDir="$MirrorDir/ohos/entry/libs/$Libs"
    if [ -d "$MirrorDir/ohos/entry" ]; then
        mkdir -p "$DestDir"
        cp -f "$So" "$DestDir/libxianyu_core.so"
        echo "copied to: $DestDir/libxianyu_core.so"
    else
        echo "[ohos-rust] WARN: ohos/entry missing ($MirrorDir) - run build-ohos.sh first; artifact kept under $TargetDir" >&2
    fi
done

if [ -n "$failed" ]; then
    echo "[ohos-rust] some targets failed:$failed. Troubleshoot: LIBCLANG_PATH=$LIBCLANG_PATH / sysroot / linker cmd in $ToolchainDir" >&2
    exit 1
fi
echo ""
echo "== all done =="

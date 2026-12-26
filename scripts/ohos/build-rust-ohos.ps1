# build-rust-ohos.ps1 - cross-compile libxianyu_core.so for OpenHarmony/HarmonyOS NEXT
#
# Targets: aarch64-unknown-linux-ohos (real device, default) + x86_64-unknown-linux-ohos
#          (emulator; opt-in via -Emu — hvigor packages ohos/entry/libs as-is, so a
#          stray x86_64 copy turns every device release HAP into +16MB dead weight)
# Rust Tier 2 targets, distributed by rustup.
# Toolchain source: HarmonyOS SDK shipped with DevEco Studio (native/llvm + native/sysroot)
#
# Usage:
#   ./scripts/build-rust-ohos.ps1                          # device arch, auto-detect SDK
#   ./scripts/build-rust-ohos.ps1 -Emu                     # device + emulator archs
#   ./scripts/build-rust-ohos.ps1 -Archs aarch64           # explicit arch list
#   ./scripts/build-rust-ohos.ps1 -SdkRoot <SDK root>      # SDK dir containing native/llvm/bin/clang.exe
#   ./scripts/build-rust-ohos.ps1 -RustDir <rust crate>    # xianyu_core crate dir (default: main project)
#
# flutter-hvigor-plugin also invokes this script automatically with -Archs
# derived from the flutter build's TARGET_PLATFORM, then prunes stale-arch
# copies of libxianyu_core.so from ohos/entry/libs (arch parity with the
# engine/dart AOT, so hap/app packages never carry a wrong-arch rust so).
#
# Artifacts:
#   <rust>/target/<target>/release/libxianyu_core.so
#   auto-copied to ohos/entry/libs/{arm64-v8a[,x86_64]}/ when ohos/entry exists
param(
    [string]$SdkRoot = "",
    [string]$RustDir = "",
    [string[]]$Archs = @(),
    [switch]$Emu
)
if ($Archs.Count -eq 0) { $Archs = if ($Emu) { @('aarch64', 'x86_64') } else { @('aarch64') } }
# hvigor plugin passes archs as one comma-joined token (powershell -File binds it to a single string)
if ($Archs.Count -eq 1 -and $Archs[0].Contains(',')) { $Archs = $Archs[0] -split ',' | ForEach-Object { $_.Trim() } }

$ErrorActionPreference = 'Continue' # native tool stderr must not abort; explicit LASTEXITCODE checks below

# ---- 0. directory layout ----
# This script lives in <main project>\scripts\ohos\; the .so artifacts are
# copied into the project's own ohos/entry/libs (in-place build). Set
# XIANYU_OHOS_MIRROR to restore the legacy space-free mirror dir.
$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path        # scripts\ohos
$ProjectRoot = Split-Path -Parent (Split-Path -Parent $ScriptDir)    # main project
$MirrorDir  = if ($env:XIANYU_OHOS_MIRROR) { $env:XIANYU_OHOS_MIRROR } else { $ProjectRoot }

# Rust crate dir resolution: param > env > main project rust\
if (-not $RustDir -and $env:XIANYU_RUST_DIR) { $RustDir = $env:XIANYU_RUST_DIR }
if (-not $RustDir) { $RustDir = Join-Path $ProjectRoot 'rust' }
if (-not (Test-Path (Join-Path $RustDir 'Cargo.toml'))) { throw "xianyu_core crate not found: $RustDir" }

# ---- 1. cargo / rustup ----
$CargoBin = Join-Path $env:USERPROFILE '.cargo\bin'
if (Test-Path $CargoBin) { $env:PATH = "$CargoBin;$env:PATH" }
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { throw 'cargo not found - install Rust toolchain first' }
if (-not (Get-Command rustup -ErrorAction SilentlyContinue)) { throw 'rustup not found' }

# ---- 1.5 lld rejects non-ASCII paths (CN username breaks linking):
# junction/subst get canonicalized back by rustc, so hard-copy the toolchain
# to an ASCII path and call the real cargo/rustc (bypassing rustup proxies).
# native tools emit UTF-8; a GBK console decodes it as mojibake and poisons
# captured paths (CN username becomes garbage -> nonexistent dir, exit 16)
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
$SysrootProbe = (& rustc --print sysroot 2>$null | Select-Object -First 1)
if ($SysrootProbe -and -not (Test-Path (Join-Path $SysrootProbe 'lib\rustlib'))) {
    # probed path unusable (encoding still wrong) - derive from RUSTUP_HOME
    $RustupHome = if ($env:RUSTUP_HOME) { $env:RUSTUP_HOME } else { Join-Path $env:USERPROFILE '.rustup' }
    $alt = Join-Path $RustupHome 'toolchains\stable-x86_64-pc-windows-msvc'
    if (Test-Path (Join-Path $alt 'lib\rustlib')) { $SysrootProbe = $alt }
}
if ($SysrootProbe -and ($SysrootProbe -match '[^\x00-\x7F]')) {
    $TcAscii = 'C:\rust-ohos-tc'
    if (-not (Test-Path "$TcAscii\bin\rustc.exe")) {
        Write-Host "Copying Rust toolchain to ASCII path $TcAscii (one-time, ~1GB, local copy)..."
        New-Item -ItemType Directory -Force -Path $TcAscii | Out-Null
        $rc = & robocopy $SysrootProbe $TcAscii /E /NFL /NDL /NJH /NJS /NP /R:3 /W:2 2>&1
        if ($LASTEXITCODE -ge 8) {
            $rc | Select-Object -Last 30 | ForEach-Object { Write-Host "$_" }
            throw "robocopy toolchain copy failed (exit=$LASTEXITCODE)"
        }
        Write-Host "Toolchain copy done"
    } else {
        # incremental sync: rustup target add installs std into the ORIGINAL
        # toolchain; the static copy must pick up new targets or rustc fails
        # with E0463 (can't find crate for core/std)
        $rc = & robocopy "$SysrootProbe\lib\rustlib" "$TcAscii\lib\rustlib" /E /NFL /NDL /NJH /NJS /NP /R:3 /W:2 2>&1
        if ($LASTEXITCODE -ge 8) {
            $rc | Select-Object -Last 30 | ForEach-Object { Write-Host "$_" }
            throw "robocopy rustlib sync failed (exit=$LASTEXITCODE)"
        }
    }
    Set-Item -Path 'env:RUSTUP_TOOLCHAIN' -Value 'stable-x86_64-pc-windows-msvc'
    $env:PATH = "$TcAscii\bin;$env:PATH"
    Write-Host "Switched to ASCII toolchain: $TcAscii"
}

# ---- 2. locate OHOS SDK (native/llvm/bin/clang.exe) ----
function Find-SdkRoot([string]$root) {
    if (-not $root -or -not (Test-Path $root)) { return $null }
    $cands = @(
        (Join-Path $root 'native\llvm\bin\clang.exe'),
        (Join-Path $root 'default\openharmony\native\llvm\bin\clang.exe')
    )
    foreach ($c in $cands) {
        if (Test-Path $c) {
            return (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $c)))
        }
    }
    $hits = Get-ChildItem -Path $root -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        Get-ChildItem -Path $_.FullName -Directory -ErrorAction SilentlyContinue
    } | ForEach-Object { Join-Path $_.FullName 'native\llvm\bin\clang.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($hits) { return (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $hits))) }
    return $null
}

$NativeRoot = $null
foreach ($cand in @(
        $SdkRoot, $env:DEVECO_SDK_HOME, $env:HOS_SDK_HOME, $env:OHOS_SDK_HOME, $env:OHOS_BASE_SDK_HOME,
        'C:\Program Files\Huawei\DevEco Studio\sdk',
        'D:\Program Files\Huawei\DevEco Studio\sdk',
        (Join-Path $env:LOCALAPPDATA 'Huawei\Sdk'),
        (Join-Path $env:USERPROFILE 'Huawei\Sdk'))) {
    if ($NativeRoot) { break }
    $NativeRoot = Find-SdkRoot $cand
}
if (-not $NativeRoot) {
    throw "HarmonyOS SDK not found (native/llvm/bin/clang.exe). Install DevEco Studio first or pass -SdkRoot explicitly."
}
$Clang    = Join-Path $NativeRoot 'llvm\bin\clang.exe'
$Clangpp  = Join-Path $NativeRoot 'llvm\bin\clang++.exe'
$LlvmAr   = Join-Path $NativeRoot 'llvm\bin\llvm-ar.exe'
$LlvmRan  = Join-Path $NativeRoot 'llvm\bin\llvm-ranlib.exe'
$Sysroot  = Join-Path $NativeRoot 'sysroot'
Write-Host "SDK native: $NativeRoot"
if (-not (Test-Path $Sysroot)) { throw "sysroot not found: $Sysroot" }

# bindgen (rquickjs needs libclang): prefer SDK-bundled, fallback to local LLVM
$LibclangDir = Join-Path $NativeRoot 'llvm\bin'
if (-not (Test-Path (Join-Path $LibclangDir 'libclang.dll'))) {
    if (Test-Path 'C:\Program Files\LLVM\bin\libclang.dll') {
        $LibclangDir = 'C:\Program Files\LLVM\bin'
    } else {
        Write-Warning 'libclang.dll not found: rquickjs(bindgen) may fail. Consider: winget install LLVM.LLVM'
    }
}
Set-Item -Path 'env:LIBCLANG_PATH' -Value $LibclangDir

# 16 KB page size 对齐：与 Android 端 gradle-rust-hook.ps1 同理，显式钉死 LOAD 段
# 16KB 对齐，不依赖工具链默认值；对 4KB 内核设备完全兼容（仅段填充变大）。
# RUSTFLAGS 环境变量优先级高于 cargo config；已设置时追加而非覆盖。
$alignFlag = "-C link-arg=-Wl,-z,max-page-size=16384"
if ([string]::IsNullOrEmpty($env:RUSTFLAGS)) {
    Set-Item -Path 'env:RUSTFLAGS' -Value $alignFlag
} elseif ($env:RUSTFLAGS -notlike "*max-page-size*") {
    Set-Item -Path 'env:RUSTFLAGS' -Value "$($env:RUSTFLAGS) $alignFlag"
}

# ---- 3. per-arch build ----
# map: rust arch triple -> clang target triple / env suffix / libs dir name
$ArchMap = @{
    'aarch64' = @{ Rust='aarch64-unknown-linux-ohos'; Clang='aarch64-linux-ohos'; Env='aarch64_unknown_linux_ohos'; Libs='arm64-v8a' }
    'x86_64'  = @{ Rust='x86_64-unknown-linux-ohos';  Clang='x86_64-linux-ohos';  Env='x86_64_unknown_linux_ohos';  Libs='x86_64' }
}

# linker wrapper dir must be space-free (cargo passes it through cc chains)
# 包装脚本由本脚本自动生成：XIANYU_OHOS_TOOLCHAIN 优先，默认仓库旁 .tools\ohos-toolchain
$ToolchainDir = if ($env:XIANYU_OHOS_TOOLCHAIN) {
    $env:XIANYU_OHOS_TOOLCHAIN
} else {
    Join-Path (Join-Path (Split-Path -Parent $ProjectRoot) '.tools') 'ohos-toolchain'
}
New-Item -ItemType Directory -Force -Path $ToolchainDir | Out-Null

$failed = @()
foreach ($arch in $Archs) {
    $m = $ArchMap[$arch]
    if (-not $m) { throw "unknown arch: $arch (valid: aarch64, x86_64)" }
    $Target = $m.Rust; $ClangTarget = $m.Clang; $CargoEnvT = $m.Env
    Write-Host ""
    Write-Host "== building $Target ==" -ForegroundColor Cyan

    # rustup target
    $Installed = & rustup target list --installed 2>$null
    if ($Installed -notcontains $Target) {
        Write-Host "installing rust target: $Target"
        & rustup target add $Target
        if ($LASTEXITCODE -ne 0) { throw "rustup target add $Target failed" }
    }

    # linker / CC wrappers (clang needs --target/--sysroot)
    $LinkerCmd   = Join-Path $ToolchainDir "$Target-clang.cmd"
    $LinkerxxCmd = Join-Path $ToolchainDir "$Target-clang++.cmd"
    $inner   = '"{0}" --target={1} --sysroot="{2}" -D__MUSL__ %*' -f $Clang, $ClangTarget, $Sysroot
    [System.IO.File]::WriteAllText($LinkerCmd, "@echo off`r`n$inner`r`n", [System.Text.UTF8Encoding]::new($false))
    $innerxx = '"{0}" --target={1} --sysroot="{2}" -D__MUSL__ %*' -f $Clangpp, $ClangTarget, $Sysroot
    [System.IO.File]::WriteAllText($LinkerxxCmd, "@echo off`r`n$innerxx`r`n", [System.Text.UTF8Encoding]::new($false))

    # build env (per-target, uppercase var name for linker per cargo convention)
    Set-Item -Path "env:CARGO_TARGET_$($CargoEnvT.ToUpper())_LINKER" -Value $LinkerCmd
    Set-Item -Path "env:CC_$CargoEnvT"  -Value $LinkerCmd
    Set-Item -Path "env:CXX_$CargoEnvT" -Value $LinkerxxCmd
    if (Test-Path $LlvmAr)  { Set-Item -Path "env:AR_$CargoEnvT" -Value $LlvmAr }
    if (Test-Path $LlvmRan) { Set-Item -Path "env:RANLIB_$CargoEnvT" -Value $LlvmRan }

    $bindgenArgs = '--sysroot="{0}" -D__MUSL__ -I"{0}/usr/include"' -f $Sysroot
    Set-Item -Path 'env:BINDGEN_EXTRA_CLANG_ARGS' -Value $bindgenArgs
    Set-Item -Path "env:BINDGEN_EXTRA_CLANG_ARGS_$CargoEnvT" -Value $bindgenArgs

    Write-Host "cargo build --release --target $Target"
    & cargo build --release --target $Target --manifest-path (Join-Path $RustDir 'Cargo.toml')
    if ($LASTEXITCODE -ne 0) {
        Write-Host "build FAILED for $Target" -ForegroundColor Red
        $failed += $Target
        continue
    }

    # copy artifact into ohos/entry/libs (hvigor packages it into the HAP)
    # CARGO_TARGET_DIR（全机共享编译缓存）优先，未设时回退 rust\target
    $TargetDir = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $RustDir 'target' }
    $So = Join-Path $TargetDir "$Target\release\libxianyu_core.so"
    if (-not (Test-Path $So)) { throw "artifact missing: $So" }
    $SoInfo = Get-Item $So
    Write-Host ("artifact: {0}  ({1:N1} MB)" -f $So, ($SoInfo.Length / 1MB))

    $DestDir = Join-Path $MirrorDir "ohos\entry\libs\$($m.Libs)"
    if (Test-Path (Join-Path $MirrorDir 'ohos\entry')) {
        New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
        Copy-Item $So (Join-Path $DestDir 'libxianyu_core.so') -Force
        Write-Host "copied to: $DestDir\libxianyu_core.so"
    } else {
        Write-Warning "ohos/entry missing ($MirrorDir) - run build-ohos.ps1 first; artifact kept under $TargetDir"
    }
}

if ($failed.Count -gt 0) {
    throw "some targets failed: $($failed -join ', '). Troubleshoot: LIBCLANG_PATH=$LibclangDir / sysroot / linker cmd in $ToolchainDir"
}
Write-Host ''
Write-Host '== all done ==' -ForegroundColor Green

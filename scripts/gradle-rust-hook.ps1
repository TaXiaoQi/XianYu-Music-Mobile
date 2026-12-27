$ErrorActionPreference = "Stop"
$realSource = Split-Path -Parent $PSScriptRoot

if ($env:XIANMU_SKIP_RUST -eq "1") { exit 0 }

# 持久环境里的 RUSTC_WRAPPER=sccache 与 ascii-env 拷贝版 rustc 在本机安全策略下
# 创建临时目录/写 .d 依赖文件均报 os error 5（拒绝访问）。子进程统一走标准工具链，
# 并从显式 ProcessStartInfo 环境中剔除（ProcessStartInfo 继承当前进程环境快照）。
foreach ($k in @("RUSTC_WRAPPER", "RUSTC_WORKSPACE_WRAPPER", "RUSTC", "CARGO_MAKEFLAGS")) {
    Remove-Item "Env:$k" -ErrorAction SilentlyContinue
}

$soFile     = Join-Path $realSource "android\app\src\main\jniLibs\arm64-v8a\libxianyu_core.so"
$bindings   = Join-Path $realSource "lib\src\rust\frb_generated.dart"
$rustSrcDir = Join-Path $realSource "rust\src"
# 核心引擎 crate（引擎代码都在这里，漏掉会导致改动后 .so 判定「新鲜」跳过重编译）
$coreSrcDir = Join-Path $realSource "rust\core\src"
$hookLog    = Join-Path $realSource "build\rust-hook.log"
# cargo target 目录：设了 CARGO_TARGET_DIR（全机共享编译缓存，跨仓库复用 host/
# android/ohos 等各 triple 的依赖产物）时用它；未设时回退仓库内 rust\target，
# 保持未配置机器行为不变。
$cargoTargetDir = if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $realSource "rust\target" }
New-Item (Split-Path $hookLog) -ItemType Directory -Force | Out-Null

$rustFiles = @(
    Get-ChildItem $rustSrcDir -Recurse -Filter "*.rs" -File
    Get-ChildItem $coreSrcDir -Recurse -Filter "*.rs" -File -ErrorAction SilentlyContinue
) | Where-Object { $_.Name -ne "frb_generated.rs" }
$configFiles = @()
foreach ($f in @("rust\Cargo.toml", "rust\Cargo.lock", "flutter_rust_bridge.yaml")) {
    $p = Join-Path $realSource $f
    if (Test-Path $p) { $configFiles += Get-Item $p }
}
$newestRust = ($rustFiles | Measure-Object LastWriteTime -Maximum).Maximum

$needSo = $true
if (Test-Path $soFile) {
    $soTime = (Get-Item $soFile).LastWriteTime
    $newestAll = @($newestRust, (($configFiles | Measure-Object LastWriteTime -Maximum).Maximum)) | Measure-Object -Maximum | Select-Object -ExpandProperty Maximum
    if ($newestAll -le $soTime) { $needSo = $false }
}

$needCodegen = $true
if (Test-Path $bindings) {
    if ($newestRust -le (Get-Item $bindings).LastWriteTime) { $needCodegen = $false }
}

if (-not $needSo -and -not $needCodegen) { exit 0 }

Write-Host "[rust-hook] Building Rust..." -ForegroundColor Yellow

$cargoBin = if ($env:CARGO_HOME) {
    Join-Path $env:CARGO_HOME "bin"
} else {
    Join-Path $env:USERPROFILE ".cargo\bin"
}
if (-not (Test-Path $cargoBin)) {
    $cargoCmd = Get-Command cargo -ErrorAction SilentlyContinue
    if ($cargoCmd) { $cargoBin = Split-Path $cargoCmd.Source -Parent }
}
# ASCII 工具链拷贝（Windows 中文用户名路径会导致 NDK 链接失败时使用）：
# XIANYU_ASCII_TOOLS 环境变量优先，默认取仓库旁 .tools\ascii-env（相对仓库推导，
# 无绝对路径依赖）；均不存在时走下方默认 NDK 回退，ASCII 用户名机器无需拷贝。
$asciiBase = if ($env:XIANYU_ASCII_TOOLS) {
    $env:XIANYU_ASCII_TOOLS
} else {
    Join-Path (Join-Path (Split-Path -Parent $realSource) '.tools') 'ascii-env'
}
# Windows 中文用户名下 TEMP 含非 ASCII：MSVC link.exe / cargo-expand 写临时文件会
# 报拒绝访问（os error 5）或 LNK1104；仅覆盖下方两个子进程的 TEMP/TMP，不污染
# 当前 shell（ProcessStartInfo 显式注入，其余子进程经其继承）。
$asciiTmpOverride = $null
if ("$env:TEMP$env:TMP" -match '[^\x00-\x7F]') {
    # 优先共享缓存盘（ASCII 路径且空间大，LTO 链接临时文件可达数 GB）：
    # CARGO_TARGET_DIR 所在盘存在时用其同级 tmp，否则沿用 .tools\ascii-env\tmp。
    $asciiTmp = $null
    if ($env:CARGO_TARGET_DIR) {
        $cacheDrive = Split-Path -Qualifier $env:CARGO_TARGET_DIR
        if (Test-Path $cacheDrive) {
            $asciiTmp = Join-Path (Split-Path -Parent $env:CARGO_TARGET_DIR) 'tmp'
        }
    }
    if (-not $asciiTmp) { $asciiTmp = Join-Path $asciiBase 'tmp' }
    if ($asciiTmp -match '[^\x00-\x7F]') {
        $asciiTmp = Join-Path $env:PUBLIC 'XianyuMusic\tmp'
    }
    New-Item -ItemType Directory -Force -Path $asciiTmp | Out-Null
    $asciiTmpOverride = $asciiTmp
}
# ascii-env 内的 ndk-copy/clang 与 rust-tc-real/rustc 在本机被禁止写输出文件，
# 统一使用官方 Android SDK NDK；若 NDK 路径含非 ASCII 字符（中文用户名），通过
# Public 下的纯 ASCII Junction 引用，避免 clang/ld.lld 打开中文 sysroot 失败。
$env:ANDROID_HOME     = "$env:LOCALAPPDATA\Android\Sdk"
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
$ndkRoot = Join-Path $env:ANDROID_HOME "ndk"
if (Test-Path $ndkRoot) {
    $cands = @(Get-ChildItem $ndkRoot -Directory | Sort-Object Name -Descending |
        Where-Object { Test-Path (Join-Path $_.FullName 'toolchains\llvm\prebuilt\windows-x86_64\bin\clang.exe') })
    $ndkVer = $cands | Where-Object { $_.Name -eq '27.1.12297006' } | Select-Object -First 1
    if (-not $ndkVer) { $ndkVer = $cands | Select-Object -First 1 }
    if ($ndkVer) {
        $ndkPath = $ndkVer.FullName
        if ("$ndkPath" -match '[^\x00-\x7F]') {
            $asciiNdkLink = Join-Path $env:PUBLIC "XianyuMusic\android-ndk-$($ndkVer.Name)"
            if (-not (Test-Path $asciiNdkLink)) {
                New-Item -ItemType Directory -Force -Path (Split-Path $asciiNdkLink) | Out-Null
                cmd /c mklink /J "`"$asciiNdkLink`"" "`"$ndkPath`"" | Out-Null
            }
            if (Test-Path $asciiNdkLink) { $ndkPath = $asciiNdkLink }
        }
        $env:ANDROID_NDK_HOME = $ndkPath
        $env:ANDROID_NDK_ROOT = $ndkPath
    }
}
$env:Path = "$cargoBin;" + $env:Path

if ($needCodegen) {
    Write-Host "[rust-hook] Generating Dart bindings..." -ForegroundColor Cyan
    # 先快照现有 Dart 绑定内容：codegen 产出是确定性的，Rust 逻辑变更（未动
    # API）时产物逐字节不变 → debug 构建无需中断（Dart 内核快照编译先于
    # Gradle，只有绑定内容真的变了才必须重跑，与鸿蒙的一轮过体验对齐）。
    $dartGenDir = Join-Path $realSource "lib\src\rust"
    $beforeHash = @{}
    Get-ChildItem $dartGenDir -Recurse -Filter "*.dart" -File | ForEach-Object {
        $beforeHash[$_.FullName] = (Get-FileHash $_.FullName -Algorithm SHA256).Hash
    }
    $codegenExe = Join-Path $cargoBin "flutter_rust_bridge_codegen.exe"
    if (-not (Test-Path $codegenExe)) { $codegenExe = "flutter_rust_bridge_codegen" }
    $uncPrefix = [string][char]92 + [char]92 + [char]63 + [char]92
    $rustRoot = $uncPrefix + (Join-Path $realSource 'rust')
    $rustOut = $uncPrefix + (Join-Path $realSource 'rust\src\frb_generated.rs')
    Push-Location $realSource
    try {
        $pInfo = New-Object System.Diagnostics.ProcessStartInfo
        $pInfo.FileName = $codegenExe
        $pInfo.Arguments = "generate --rust-root `"$rustRoot`" --rust-output `"$rustOut`""
        $pInfo.WorkingDirectory = $realSource
        $pInfo.UseShellExecute = $false
        $pInfo.RedirectStandardOutput = $true
        $pInfo.RedirectStandardError = $true
        $pInfo.CreateNoWindow = $true
        # Windows 中文用户名 TEMP 问题的子进程覆盖（见 asciiTmpOverride 说明）。
        if ($asciiTmpOverride) {
            $pInfo.EnvironmentVariables["TEMP"] = $asciiTmpOverride
            $pInfo.EnvironmentVariables["TMP"]  = $asciiTmpOverride
        }
        # rquickjs-sys 0.12+ 的 bindgen 需要 libclang：机器装有 LLVM 时自动注入路径
        # （Gradle daemon 不继承新装软件的 PATH 变更，须显式传入）。
        $llvmBin = "C:\Program Files\LLVM\bin"
        if ((Test-Path (Join-Path $llvmBin "libclang.dll")) -and -not $pInfo.EnvironmentVariables.ContainsKey("LIBCLANG_PATH")) {
            $pInfo.EnvironmentVariables["LIBCLANG_PATH"] = $llvmBin
        }
        # 本机 NDK sysroot 缺 stdbool.h 等编译器头文件：把 LLVM 自带的 clang 内置
        # 头文件目录追加进 bindgen 搜索路径（进程环境变量，子进程继承）。
        if (Test-Path (Join-Path $llvmBin "libclang.dll")) {
            $clangRes = Get-ChildItem "C:\Program Files\LLVM\lib\clang" -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | Select-Object -First 1
            if ($null -ne $clangRes) {
                $inc = (Join-Path $clangRes.FullName "include").Replace("\", "/")
                $extra = "-I$inc"
                if ($env:BINDGEN_EXTRA_CLANG_ARGS) {
                    $env:BINDGEN_EXTRA_CLANG_ARGS = "$($env:BINDGEN_EXTRA_CLANG_ARGS) $extra"
                } else {
                    $env:BINDGEN_EXTRA_CLANG_ARGS = $extra
                }
            }
        }
        $p = [System.Diagnostics.Process]::Start($pInfo)
        $tOut = $p.StandardOutput.ReadToEndAsync()
        $tErr = $p.StandardError.ReadToEndAsync()
        $p.WaitForExit()
        $stdout = $tOut.Result
        $stderr = $tErr.Result
        Set-Content -Path $hookLog -Value ($stdout + "`n" + $stderr) -Encoding UTF8
        if ($p.ExitCode -ne 0) {
            Get-Content $hookLog -Tail 20 | Write-Host
            throw "[rust-hook] Codegen failed (exit=$($p.ExitCode))"
        }
        # codegen 产出与现有绑定内容相同时不重写文件 → mtime 不更新 →
        # 下次仍判定 needCodegen → debug 构建死循环退出码 3。强制刷新
        # mtime 保证与 rust 源的新旧比较必然收敛。
        if (Test-Path $bindings) {
            (Get-Item $bindings).LastWriteTime = Get-Date
        }
        # 对比 codegen 前后绑定内容：逐字节一致说明只是 Rust 逻辑变更，
        # 本轮构建直接放行；内容变了（API 变更）才在末尾以退出码 3 提示重跑。
        $bindingsChanged = $false
        $afterFiles = Get-ChildItem $dartGenDir -Recurse -Filter "*.dart" -File
        foreach ($f in $afterFiles) {
            $h = (Get-FileHash $f.FullName -Algorithm SHA256).Hash
            if (-not $beforeHash.ContainsKey($f.FullName) -or $beforeHash[$f.FullName] -ne $h) {
                $bindingsChanged = $true; break
            }
        }
        if (-not $bindingsChanged -and $afterFiles.Count -ne $beforeHash.Count) { $bindingsChanged = $true }
    } finally { Pop-Location }
}

if ($needSo) {
    Write-Host "[rust-hook] Compiling .so..." -ForegroundColor Cyan
    Push-Location (Join-Path $realSource "rust")
    try {
        $cargoExe = Join-Path $cargoBin "cargo.exe"
        if (-not (Test-Path $cargoExe)) { $cargoExe = "cargo" }
        $pInfo = New-Object System.Diagnostics.ProcessStartInfo
        $pInfo.FileName = $cargoExe
        # 绕过 cargo-ndk 链接包装器（其转发的非 UTF-8 中文路径会让 ld.lld 打不开 sysroot 库）：
        # 直接用官方 NDK clang 链接器跑纯 cargo build，并通过显式 ASCII --sysroot 规避
        # 中文 .rustup 路径被 ld.lld 窄字符 fopen 读取失败的问题。
        $pInfo.Arguments = "build --release --target aarch64-linux-android -p xianyu_mobile"
        $pInfo.WorkingDirectory = Join-Path $realSource "rust"
        $pInfo.UseShellExecute = $false
        $pInfo.CreateNoWindow = $true

        # 显式清理子进程里的包装器与失效环境（含持久环境继承的 sccache）
        foreach ($k in @("RUSTC_WRAPPER", "RUSTC_WORKSPACE_WRAPPER", "RUSTC", "CARGO_MAKEFLAGS", "BINDGEN_EXTRA_CLANG_ARGS")) {
            if ($pInfo.EnvironmentVariables.ContainsKey($k)) { $pInfo.EnvironmentVariables.Remove($k) }
        }

        $live = ($env:XIANMU_RUST_LIVE -eq "1")
        $pInfo.RedirectStandardOutput = (-not $live)
        $pInfo.RedirectStandardError = (-not $live)

        # 子进程 TEMP/TMP 始终使用纯 ASCII 路径，杜绝 sccache/链接器临时文件中文路径问题
        $childTmp = if ($asciiTmpOverride) { $asciiTmpOverride } else { Join-Path $env:PUBLIC "XianyuMusic\tmp" }
        if ("$childTmp" -match '[^\x00-\x7F]') { $childTmp = "C:\Windows\Temp" }
        New-Item -ItemType Directory -Force -Path $childTmp | Out-Null
        $pInfo.EnvironmentVariables["TEMP"] = $childTmp
        $pInfo.EnvironmentVariables["TMP"]  = $childTmp
        $pInfo.EnvironmentVariables["CARGO_INCREMENTAL"] = "0"
        $pInfo.EnvironmentVariables["CARGO_TARGET_DIR"] = $cargoTargetDir

        # Rust sysroot 的 ASCII Junction（rustc 会 canonicalize RUSTUP_HOME，故用显式 --sysroot 字符串）
        $rustupHomeDir = if ($env:RUSTUP_HOME) { $env:RUSTUP_HOME } else { Join-Path $env:USERPROFILE ".rustup" }
        $tcRoot = Join-Path $rustupHomeDir "toolchains"
        $tcDir = Get-ChildItem $tcRoot -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path (Join-Path $_.FullName "lib\rustlib\aarch64-linux-android\lib") } |
            Sort-Object Name -Descending | Select-Object -First 1
        if (-not $tcDir) { throw "[rust-hook] 未找到含 aarch64-linux-android 标准库的工具链 (rustup target add aarch64-linux-android)" }
        $pubRoot = Join-Path $env:PUBLIC "XianyuMusic"
        $tcLink = Join-Path $pubRoot "rustup-toolchains"
        if (-not (Test-Path $tcLink)) {
            New-Item -ItemType Directory -Force -Path $pubRoot | Out-Null
            cmd /c mklink /J "`"$tcLink`"" "`"$tcRoot`"" | Out-Null
        }
        $tcBase = if (Test-Path (Join-Path $tcLink $tcDir.Name)) { $tcLink } else { $tcRoot }
        $sysrootFwd = (Join-Path $tcBase $tcDir.Name).Replace("\", "/")

        # NDK 工具链路径（上方已确保非 ASCII 时转为 ASCII Junction）
        $ndkFwd = "$env:ANDROID_NDK_HOME".Replace("\", "/")
        $llvmBinDir = "$env:ANDROID_NDK_HOME\toolchains\llvm\prebuilt\windows-x86_64\bin"
        $clangResVer = (Get-ChildItem "$env:ANDROID_NDK_HOME\toolchains\llvm\prebuilt\windows-x86_64\lib\clang" -Directory |
            Sort-Object Name -Descending | Select-Object -First 1).Name
        $ndkResIncFwd = "$ndkFwd/toolchains/llvm/prebuilt/windows-x86_64/lib/clang/$clangResVer/include"
        $ndkUnwindLibFwd = "$ndkFwd/toolchains/llvm/prebuilt/windows-x86_64/lib/clang/$clangResVer/lib/linux/aarch64"
        $ndkSysrootFwd = "$ndkFwd/toolchains/llvm/prebuilt/windows-x86_64/sysroot"

        $pInfo.EnvironmentVariables["CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER"] = "$llvmBinDir\aarch64-linux-android21-clang.cmd"
        $pInfo.EnvironmentVariables["CC_aarch64_linux_android"] = "$llvmBinDir\clang.exe"
        $pInfo.EnvironmentVariables["CXX_aarch64_linux_android"] = "$llvmBinDir\clang++.exe"
        $pInfo.EnvironmentVariables["AR_aarch64_linux_android"] = "$llvmBinDir\llvm-ar.exe"
        $pInfo.EnvironmentVariables["CFLAGS_aarch64_linux_android"] = "--target=aarch64-linux-android21"
        $pInfo.EnvironmentVariables["RUSTFLAGS"] = "-C link-arg=-Wl,-z,max-page-size=16384 --sysroot=$sysrootFwd -C link-arg=-L$ndkUnwindLibFwd"

        # bindgen：内置头（stdbool.h/stdint.h）统一用当前 NDK clang 自带目录，避免与 libclang 版本错配
        if (Test-Path (Join-Path $llvmBinDir "clang.exe")) { $pInfo.EnvironmentVariables["CLANG_PATH"] = "$llvmBinDir\clang.exe" }
        $llvmBin = "C:\Program Files\LLVM\bin"
        if (Test-Path (Join-Path $llvmBin "libclang.dll")) { $pInfo.EnvironmentVariables["LIBCLANG_PATH"] = $llvmBin }
        $incArg = "-I$ndkResIncFwd"
        $pInfo.EnvironmentVariables["BINDGEN_EXTRA_CLANG_ARGS"] = "--target=aarch64-linux-android21 --sysroot=$ndkSysrootFwd $incArg -I$ndkSysrootFwd/usr/include/aarch64-linux-android -I$ndkSysrootFwd/usr/include"

        $p = [System.Diagnostics.Process]::Start($pInfo)
        if ($live) {
            $p.WaitForExit()
        } else {
            $tOut = $p.StandardOutput.ReadToEndAsync()
            $tErr = $p.StandardError.ReadToEndAsync()
            $p.WaitForExit()
            $stdout = $tOut.Result
            $stderr = $tErr.Result
            Set-Content -Path $hookLog -Value ($stdout + "`n" + $stderr) -Encoding UTF8
            if ($p.ExitCode -ne 0) {
                Get-Content $hookLog -Tail 30 | Write-Host
            }
        }
        if ($p.ExitCode -ne 0) {
            throw "[rust-hook] cargo build (android arm64 release) failed (exit=$($p.ExitCode))"
        }
    } finally { Pop-Location }
    $src = Join-Path $cargoTargetDir "aarch64-linux-android\release\libxianyu_core.so"
    $dst = Join-Path $realSource "android\app\src\main\jniLibs\arm64-v8a"
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    Copy-Item $src -Destination $dst -Force
    Get-ChildItem (Join-Path $realSource "android\app\src\main\jniLibs") -Recurse -Filter "*.so" |
        Where-Object { $_.Directory.Name -ne "arm64-v8a" } |
        Remove-Item -Force
}

if ($needCodegen -and $bindingsChanged) {
    Write-Host "[rust-hook] Rust API bindings regenerated. Please re-run flutter run." -ForegroundColor Yellow
    exit 3
}
if ($needCodegen) {
    Write-Host "[rust-hook] Bindings byte-identical (Rust logic-only change); continuing." -ForegroundColor Green
}
if ($needSo) {
    Write-Host "[rust-hook] .so updated successfully" -ForegroundColor Green
}
exit 0

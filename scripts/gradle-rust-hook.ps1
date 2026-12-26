$ErrorActionPreference = "Stop"
$realSource = Split-Path -Parent $PSScriptRoot

if ($env:XIANMU_SKIP_RUST -eq "1") { exit 0 }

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
$asciiNdk   = Join-Path $asciiBase 'ndk-copy'
$asciiRustc = Join-Path $asciiBase 'rust-tc-real\bin\rustc.exe'
$env:ANDROID_HOME     = "$env:LOCALAPPDATA\Android\Sdk"
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
if (Test-Path $asciiNdk) {
    $env:ANDROID_NDK_HOME = $asciiNdk
    $env:ANDROID_NDK_ROOT = $asciiNdk
} else {
    $ndkRoot = Join-Path $env:ANDROID_HOME "ndk"
    if (Test-Path $ndkRoot) {
        $ndkVer = Get-ChildItem $ndkRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1
        if ($ndkVer) { $env:ANDROID_NDK_HOME = $ndkVer.FullName; $env:ANDROID_NDK_ROOT = $ndkVer.FullName }
    }
}
if (Test-Path $asciiRustc) { $env:RUSTC = $asciiRustc }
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
                $inc = Join-Path $clangRes.FullName "include"
                $extra = "-I`"$inc`""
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
        $pInfo.Arguments = "ndk -t arm64-v8a build --release"
        $pInfo.WorkingDirectory = Join-Path $realSource "rust"
        $pInfo.UseShellExecute = $false
        $pInfo.CreateNoWindow = $true
        # XIANMU_RUST_LIVE=1：包装器/profile 在终端前台前置调用时开启——cargo 输出
        # 直出终端（进度条实时可见），不重定向不落日志；gradle rustHook 内部调用
        # 保持「重定向 + 落 rust-hook.log」行为不变。
        $live = ($env:XIANMU_RUST_LIVE -eq "1")
        $pInfo.RedirectStandardOutput = (-not $live)
        $pInfo.RedirectStandardError = (-not $live)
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
                $inc = Join-Path $clangRes.FullName "include"
                $extra = "-I`"$inc`""
                if ($env:BINDGEN_EXTRA_CLANG_ARGS) {
                    $env:BINDGEN_EXTRA_CLANG_ARGS = "$($env:BINDGEN_EXTRA_CLANG_ARGS) $extra"
                } else {
                    $env:BINDGEN_EXTRA_CLANG_ARGS = $extra
                }
            }
        }
        # Google Play 16 KB page size（targetSdk 35+ 硬性要求）：显式钉死 LOAD 段
        # 16KB 对齐，不依赖 NDK r27+ 的默认行为（ascii-env 的 ndk-copy 等旧版工具链
        # 会回退 4KB 对齐导致 Play 拒审）。对 4KB 内核设备完全兼容，仅段填充变大。
        # RUSTFLAGS 环境变量优先级高于 cargo config；已设置时追加而非覆盖。
        $alignFlag = "-C link-arg=-Wl,-z,max-page-size=16384"
        if ($pInfo.EnvironmentVariables.ContainsKey("RUSTFLAGS")) {
            if ($pInfo.EnvironmentVariables["RUSTFLAGS"] -notlike "*max-page-size*") {
                $pInfo.EnvironmentVariables["RUSTFLAGS"] += " $alignFlag"
            }
        } else {
            $pInfo.EnvironmentVariables["RUSTFLAGS"] = $alignFlag
        }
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
            throw "[rust-hook] cargo ndk build failed (exit=$($p.ExitCode))"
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

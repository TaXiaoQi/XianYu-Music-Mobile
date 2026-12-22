@echo off
chcp 65001 >nul
setlocal EnableExtensions
title XianYu Music Mobile - Cache Clean
pushd "%~dp0" || exit /b 1

:: 用法：双击运行；命令行可传 /y 跳过结尾暂停，/n 仅列出不删除（dry-run）
set "NOPAUSE=0"
set "DRY=0"
for %%A in (%*) do (
    if /i "%%~A"=="/y" set "NOPAUSE=1"
    if /i "%%~A"=="--yes" set "NOPAUSE=1"
    if /i "%%~A"=="/n" set "DRY=1"
    if /i "%%~A"=="--dry-run" set "DRY=1"
)
set "CLEANED=0"
set "FAILED=0"

echo ============================================
echo   XianYu Music Mobile - Cache Clean
echo ============================================
echo.

echo [1/6] Flutter / Dart ...
call :clean_dir "build"
call :clean_dir ".dart_tool"
call :clean_dir "coverage"
call :clean_file ".flutter-plugins-dependencies"
for %%F in ("flutter_*.log" "analyze_out.txt") do call :clean_file "%%~F"

echo [2/6] Rust (mobile shell + core submodule) ...
call :clean_dir "rust\target"
call :clean_dir "rust\core\target"
call :clean_dir "rust\core\xy-plugin-host\target"

echo [3/6] Android ...
call :clean_dir "android\.gradle"
call :clean_dir "android\build"
call :clean_dir "android\app\build"
call :clean_dir "android\.kotlin"
call :clean_dir "android\.cxx"
call :clean_dir "android\app\.cxx"
call :clean_dir "android\app\src\main\jniLibs"
call :clean_file "android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java"

echo [4/6] HarmonyOS ...
call :clean_dir "ohos\build"
call :clean_dir "ohos\entry\build"
call :clean_dir "ohos\.hvigor"
call :clean_dir "ohos\.cxx"
call :clean_dir "ohos\entry\.cxx"
call :clean_dir "ohos\oh_modules"
call :clean_dir "ohos\entry\oh_modules"
call :clean_dir "ohos\entry\libs"
call :clean_dir "ohos\entry\src\main\resources\rawfile\flutter_assets"
for /d %%P in ("third_party\*") do (
    call :clean_dir "%%~P\ohos\build"
    call :clean_dir "%%~P\ohos\oh_modules"
    call :clean_dir "%%~P\oh_modules"
    call :clean_dir "%%~P\.dart_tool"
    call :clean_dir "%%~P\example\.dart_tool"
    call :clean_dir "%%~P\example\build"
    call :clean_dir "%%~P\build"
)

echo [5/6] iOS (generated outputs, if any) ...
call :clean_dir "ios\Pods"
call :clean_dir "ios\.symlinks"
call :clean_dir "ios\build"
call :clean_dir "ios\Frameworks"
call :clean_dir "ios\Flutter\ephemeral"
call :clean_file "ios\Flutter\Generated.xcconfig"
call :clean_file "ios\Flutter\flutter_export_environment.sh"
call :clean_dir "ios\Flutter\App.framework"
call :clean_dir "ios\Flutter\Flutter.framework"
call :clean_dir "ios\Flutter\flutter_assets"
call :clean_file "ios\Runner\GeneratedPluginRegistrant.h"
call :clean_file "ios\Runner\GeneratedPluginRegistrant.m"

echo [6/6] Logs ...
call :clean_dir "logs"

echo.
echo ============================================
if "%DRY%"=="1" (
    echo   Dry-run finished. Nothing was deleted.
) else if "%FAILED%"=="0" (
    echo   Cache cleaned! Removed %CLEANED% item^(s^).
) else (
    echo   Cleanup finished with %FAILED% item^(s^) not fully removed ^(see warnings^).
)
echo   Kept: releases\, lib\, test\, rust\src\, rust\core\src\, third_party sources,
echo         .git, android\cmake-3.22.1* ^(toolchain^), local.properties, key.properties,
echo         ohos\.sign, ios\Podfile.lock, rust\.cargo\
echo   Rebuild: flutter pub get ^&^& flutter run / flutter build apk
echo ============================================
echo.
popd
if "%NOPAUSE%"=="0" pause
exit /b 0

:clean_dir
if not exist "%~1" exit /b 0
if "%DRY%"=="1" (
    echo   [dry-run] %~1
    exit /b 0
)
echo   - %~1
rmdir /s /q "%~1" 2>nul
if exist "%~1" (
    echo     [warn] could not fully remove "%~1" - close running builds/IDEs and retry
    set /a FAILED+=1
) else (
    set /a CLEANED+=1
)
exit /b 0

:clean_file
if not exist "%~1" exit /b 0
if "%DRY%"=="1" (
    echo   [dry-run] %~1
    exit /b 0
)
echo   - %~1
del /f /q "%~1" 2>nul
if exist "%~1" (
    echo     [warn] could not remove "%~1"
    set /a FAILED+=1
) else (
    set /a CLEANED+=1
)
exit /b 0

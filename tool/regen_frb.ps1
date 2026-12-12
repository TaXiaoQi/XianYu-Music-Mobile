# 重新生成 flutter_rust_bridge 绑定，同时守住 pubspec.lock。
#
# 背景：codegen 默认会做一次 pub 解析。本项目的 pubspec_overrides.yaml 把
# audio_service 等依赖指到鸿蒙分支 / third_party，用标准 SDK 跑 pub 解析会把
# pubspec.lock 换一套来源（third_party 路径 + pub.flutter-io.cn），鸿蒙构建随之漂移。
#
# 两层防护：
#   1. flutter_rust_bridge.yaml 里已固定 no_auto_upgrade_dependency: true（默认不碰 lock）
#   2. 本脚本再兜一次：跑完比对 lock 的 SHA256，被改写就还原并以退出码 2 报错
#
# 用法（任意 SDK 环境）：
#   powershell -ExecutionPolicy Bypass -File tool/regen_frb.ps1
#   pwsh -File tool/regen_frb.ps1          （装了 PowerShell 7 时）
$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $projectRoot

$lock = Join-Path $projectRoot 'pubspec.lock'
if (-not (Test-Path $lock)) {
    throw "找不到 pubspec.lock：$lock"
}

$before = (Get-FileHash $lock -Algorithm SHA256).Hash

& flutter_rust_bridge_codegen generate --no-auto-upgrade-dependency
if ($LASTEXITCODE -ne 0) {
    throw "codegen 失败（exit $LASTEXITCODE）"
}

$after = (Get-FileHash $lock -Algorithm SHA256).Hash
if ($before -ne $after) {
    git checkout -- pubspec.lock
    Write-Warning '  pubspec.lock 被改写，已还原。说明 codegen 仍走了 pub 解析，请检查 --no-auto-upgrade-dependency 是否失效。'
    exit 2
}

Write-Host '[ok] codegen 完成，pubspec.lock 未变' -ForegroundColor Green
Write-Host '--- 生成物变更 ---'
git status --short

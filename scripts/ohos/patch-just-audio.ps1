#requires -version 5.1
# patch-just-audio.ps1 - make just_audio ohos plugin compile against local SDK (API 26 d.ts).
#
# The plugin's MediaSource wrapper predates API 26 additions to media.MediaSource
# (setTrackSelectionFilter / setRetrieveKey / getTrackSelectionFilter, since 26.0.1),
# so `class MediaSource implements media.MediaSource` no longer satisfies the
# interface and CompileArkTS fails. Stubs are inert (the player never calls them
# on this code path); they only satisfy the ArkTS compiler.
#
# Idempotent: POC-PATCH marker; re-running is a no-op. Patches every
# fluttertpc_just_audio-* checkout found in the pub cache.
# Mirrors scripts/ohos/patch-just-audio.sh (bash) for Windows PowerShell builds.
param(
    [string]$ProjectRoot = ''
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ProjectRoot) {
    $ProjectRoot = if ($env:XIANYU_OHOS_MIRROR) { $env:XIANYU_OHOS_MIRROR } else { Split-Path -Parent (Split-Path -Parent $ScriptDir) }
}
$Utf8 = [System.Text.UTF8Encoding]::new($false)

$gitCaches = New-Object System.Collections.Generic.List[string]
if ($env:PUB_CACHE) { $gitCaches.Add((Join-Path $env:PUB_CACHE 'git')) }
foreach ($root in @(
    (Split-Path -Parent $ProjectRoot),
    $ProjectRoot,
    (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $ScriptDir)))
)) {
    $gitCaches.Add((Join-Path $root '.tools\pub-cache\git'))
}

$Anchor = "  getID(): string {`n    return this.ID;`n  }`n"
$Inject = @'


  // POC-PATCH: local SDK d.ts (API 26) adds these interface members; the
  // plugin predates them. Stubs only satisfy the ArkTS compiler.
  setTrackSelectionFilter(filter: media.TrackSelectionFilter): void {
    Log.d("MediaSource", "setTrackSelectionFilter - empty implement")
  }

  setRetrieveKey(key: string): void {
    Log.d("MediaSource", "setRetrieveKey - empty implement")
  }

  getTrackSelectionFilter(): media.TrackSelectionFilter | undefined {
    Log.d("MediaSource", "getTrackSelectionFilter - empty implement")
    return undefined;
  }
'@

$seen = New-Object System.Collections.Generic.HashSet[string]
$patched = 0
foreach ($dir in ($gitCaches | Select-Object -Unique)) {
    if (-not (Test-Path $dir)) { continue }
    foreach ($pkg in (Get-ChildItem $dir -Directory -Filter 'fluttertpc_just_audio-*' -ErrorAction SilentlyContinue)) {
        $f = Join-Path $pkg.FullName 'just_audio\ohos\src\main\ets\components\plugin\MediaSource.ets'
        if (-not (Test-Path $f)) { continue }
        if (-not $seen.Add($f)) { continue }
        $txt = [System.IO.File]::ReadAllText($f, $Utf8)
        if ($txt.Contains('POC-PATCH')) {
            Write-Host "already patched: $f"
            continue
        }
        # Normalize CRLF read to LF for anchor match, preserve original newline style on write.
        $lf = $txt.Replace("`r`n", "`n")
        if (-not $lf.Contains($Anchor)) {
            throw "just_audio MediaSource: getID anchor not found in $f"
        }
        $out = $lf.Replace($Anchor, $Anchor + $Inject.Replace("`r`n", "`n") + "`n")
        if ($txt.Contains("`r`n")) { $out = $out.Replace("`n", "`r`n") }
        [System.IO.File]::WriteAllText($f, $out, $Utf8)
        Write-Host "patched: $f"
        $patched++
    }
}
if ($seen.Count -eq 0) {
    Write-Host 'fluttertpc_just_audio not found in pub cache - skip patch'
} else {
    Write-Host "just_audio patch done (patched=$patched)."
}

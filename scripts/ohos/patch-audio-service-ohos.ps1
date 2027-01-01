#requires -version 5.1
# patch-audio-service-ohos.ps1 - fix fluttertpc_audio_service keepalive flag on OHOS.
#
# Upstream sets isStartContinuousTask = true BEFORE startBackgroundRunning
# resolves. If startBackgroundRunning (or getWantAgent) rejects, the flag stays
# true while no continuous task is running: later play events skip starting it
# and stop skips stopping. Move the flag into the success callback, reset it in
# both catch paths, and guard re-entrant starts while the async chain is pending.
#
# Idempotent via marker comment. Throws (exit code 1 when run via -File) if the
# expected upstream snippets are not found, never silently half-patching.
param(
    [string]$ProjectRoot = '',
    # Optional explicit AudioService.ets paths (used for isolated verification).
    [string[]]$AudioServiceFiles = @()
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $ProjectRoot) {
    $ProjectRoot = if ($env:XIANYU_OHOS_MIRROR) { $env:XIANYU_OHOS_MIRROR } else { Split-Path -Parent (Split-Path -Parent $ScriptDir) }
}

$Marker = '// xianyu-patched: bg-keepalive-flag'
$Utf8 = [System.Text.UTF8Encoding]::new($false)

if ($AudioServiceFiles.Count -eq 0) {
    $gitCaches = New-Object System.Collections.Generic.List[string]
    if ($env:PUB_CACHE) { $gitCaches.Add((Join-Path $env:PUB_CACHE 'git')) }
    foreach ($root in @(
        (Split-Path -Parent $ProjectRoot),
        $ProjectRoot,
        (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $ScriptDir)))
    )) {
        $gitCaches.Add((Join-Path $root '.tools\pub-cache\git'))
    }
    $files = New-Object System.Collections.Generic.List[string]
    foreach ($dir in ($gitCaches | Select-Object -Unique)) {
        if (-not (Test-Path $dir)) { continue }
        foreach ($pkg in (Get-ChildItem $dir -Directory -Filter 'fluttertpc_audio_service-*' -ErrorAction SilentlyContinue)) {
            $f = Join-Path $pkg.FullName 'audio_service_ohos\ohos\src\main\ets\AudioService.ets'
            if ((Test-Path $f) -and -not $files.Contains($f)) { $files.Add($f) }
        }
    }
    $AudioServiceFiles = $files.ToArray()
}

if ($AudioServiceFiles.Count -eq 0) {
    throw 'patch-audio-service-ohos: fluttertpc_audio_service AudioService.ets not found in pub cache (run ohos pub get first)'
}

$OldField = '  private isStartContinuousTask = false'
$NewField = @"
  $Marker
  private isStartContinuousTask = false
  private isContinuousTaskStarting = false
"@

$OldStart = @'
  async startContinuousTask() {
    Log.d(TAG, `startContinuousTask`);
    if (this.isStartContinuousTask) {
      return;
    }
    this.isStartContinuousTask = true;
    let context = this.ability.context;
    let wantAgentInfo: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: context?.abilityInfo.bundleName,
          abilityName: context?.abilityInfo.name
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    wantAgent.getWantAgent(wantAgentInfo).then((wantAgentObj: WantAgent) => {
      backgroundTaskManager.startBackgroundRunning(context, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
        wantAgentObj).then(() => {
        Log.d(TAG, `Succeeded in operationing startBackgroundRunning.`);
      }).catch((err: BusinessError) => {
        Log.e(TAG, `Failed to operation startBackgroundRunning. Code is ${err.code}, message is ${err.message}`);
      });
    });
  }
'@

$NewStart = @'
  async startContinuousTask() {
    Log.d(TAG, `startContinuousTask`);
    if (this.isStartContinuousTask || this.isContinuousTaskStarting) {
      return;
    }
    this.isContinuousTaskStarting = true;
    let context = this.ability.context;
    let wantAgentInfo: wantAgent.WantAgentInfo = {
      wants: [
        {
          bundleName: context?.abilityInfo.bundleName,
          abilityName: context?.abilityInfo.name
        }
      ],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: 0,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    };
    wantAgent.getWantAgent(wantAgentInfo).then((wantAgentObj: WantAgent) => {
      backgroundTaskManager.startBackgroundRunning(context, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
        wantAgentObj).then(() => {
        this.isContinuousTaskStarting = false;
        this.isStartContinuousTask = true;
        Log.d(TAG, `Succeeded in operationing startBackgroundRunning.`);
      }).catch((err: BusinessError) => {
        this.isContinuousTaskStarting = false;
        this.isStartContinuousTask = false;
        Log.e(TAG, `Failed to operation startBackgroundRunning. Code is ${err.code}, message is ${err.message}`);
      });
    }).catch((err: BusinessError) => {
      this.isContinuousTaskStarting = false;
      this.isStartContinuousTask = false;
      Log.e(TAG, `Failed to getWantAgent. Code is ${err.code}, message is ${err.message}`);
    });
  }
'@

function Replace-ExactlyOnce([string]$Text, [string]$Old, [string]$New, [string]$Label, [string]$Path) {
    $oldLf = $Old -replace "`r`n", "`n"
    $newLf = $New -replace "`r`n", "`n"
    $first = $Text.IndexOf($oldLf, [System.StringComparison]::Ordinal)
    $last = $Text.LastIndexOf($oldLf, [System.StringComparison]::Ordinal)
    if ($first -lt 0 -or $first -ne $last) {
        throw "patch-audio-service-ohos: expected snippet ($Label) not found or not unique in $Path"
    }
    return $Text.Substring(0, $first) + $newLf + $Text.Substring($first + $oldLf.Length)
}

foreach ($path in $AudioServiceFiles) {
    if (-not (Test-Path $path)) { throw "patch-audio-service-ohos: target file missing: $path" }
    $raw = [System.IO.File]::ReadAllText($path, $Utf8)
    if ($raw.Contains($Marker)) {
        Write-Host "patch-audio-service-ohos: already patched (skip): $path"
        continue
    }
    $hasCrlf = $raw.Contains("`r`n")
    $norm = $raw -replace "`r`n", "`n"
    $next = Replace-ExactlyOnce $norm $OldField $NewField 'isStartContinuousTask field' $path
    $next = Replace-ExactlyOnce $next $OldStart $NewStart 'startContinuousTask body' $path
    if (-not $next.Contains($Marker)) { throw "patch-audio-service-ohos: marker missing after replacement: $path" }
    if ($hasCrlf) { $next = $next -replace "`n", "`r`n" }
    [System.IO.File]::WriteAllText($path, $next, $Utf8)
    Write-Host "patch-audio-service-ohos: patched: $path"
}

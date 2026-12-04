# pub-state.sh - HarmonyOS/Android dual-SDK dependency state switching
# (macOS port of pub-state.ps1, 驻留态模型)
#
# The project has ONE .dart_tool/package_config.json + .flutter-plugins-dependencies.
# The official SDK (Android) and the Flutter-OH fork (HarmonyOS) generate mutually
# incompatible resolutions — fork packages reference TargetPlatform.ohos, which the
# official SDK cannot compile; conversely the official-state files lack the ohos
# section and hvigor/DevEco crash with 00305010.
#
# 驻留态模型：dependency state stays at "the platform of the last build":
#   · after ohos commands, the ohos state is KEPT (overrides + ohos lock/
#     package_config/plugins) so DevEco's hvigor FlutterTask can compile with the
#     fork state at any time;
#   · before an Android command, if the ohos state is resident, it is auto-restored
#     (restore_android_pub_state) + official pub get re-run.
#
# Usage (source this file, then call the functions):
#   source scripts/ohos/pub-state.sh
#   enter_ohos_pub_state <projectRoot>
#   exit_ohos_pub_state <projectRoot> [keep]     # keep = 驻留 (default in build flow)
#   restore_android_pub_state <projectRoot>      # self-heal before Android commands
#
# Manual recovery after an abnormal exit:
#   source scripts/ohos/pub-state.sh; restore_android_pub_state .

# enter the ohos dependency state (mutex + overrides + lock snapshot + forced re-resolution)
enter_ohos_pub_state() {
    local Root="$1" ScriptDir="$2"
    local Mutex="$Root/build/ohos/.pub-state-active"
    if [ -f "$Mutex" ]; then
        local ownerPid
        ownerPid=$(head -1 "$Mutex" 2>/dev/null | tr -dc '0-9')
        if [ -n "$ownerPid" ] && kill -0 "$ownerPid" 2>/dev/null; then
            echo "[ohos-pub] 鸿蒙依赖态被 PID $ownerPid 占用（另一场 ohos 构建进行中）。请等它结束后再试，切勿并发跑安卓构建。" >&2
            return 1
        fi
        echo '[ohos-pub] 清理陈旧互斥标记（属主进程已退出）'
    fi
    mkdir -p "$(dirname "$Mutex")"
    printf '%s\n%s\n' "$$" "$(date +%Y-%m-%dT%H:%M:%S)" > "$Mutex"
    # 驻留态标记：enter 置 ohos（exit keep 保持，restore 置回 android）
    mkdir -p "$Root/build/ohos"
    printf 'ohos\n' > "$Root/build/ohos/.pub-state-current"
    # overrides：模板是唯一事实源，每次强制重写（防模板新增条目后旧文件滞留）
    cp -f "$ScriptDir/pubspec-ohos-overrides.yaml" "$Root/pubspec_overrides.yaml"
    # lock 备份：首次进入时快照 Android/iOS 干净解析态；之后每次进入都先回到
    # 干净态再让 pub get 重解析，保证 ohos 解析可复现
    local backup="$Root/build/ohos/pubspec.lock.android" lock="$Root/pubspec.lock"
    if [ ! -f "$backup" ] && [ -f "$lock" ]; then
        mkdir -p "$(dirname "$backup")"
        cp -f "$lock" "$backup"
        echo '[ohos-pub] pubspec.lock snapshot saved (android state)'
    fi
    [ -f "$backup" ] && cp -f "$backup" "$lock"
    # 强制 fork 重新 pub get：android 快照的 package_config 会让 fork 的依赖新鲜
    # 度检查误判"无需解析"→ .flutter-plugins-dependencies 停留在官方格式（无
    # ohos 段），hvigor 插件读之即崩（00305010）。删掉两者强制重生成完整 ohos 态。
    rm -f "$Root/.dart_tool/package_config.json" "$Root/.flutter-plugins-dependencies"
    add_xianyu_just_audio_proxy_guard "$Root"
    echo '[ohos-pub] entered ohos dependency state (overrides + forced re-resolution)'
}

# just_audio 鸿蒙 fork 代理补丁（幂等）：AVPlayer 切源后仍用旧 key 重放请求，
# fork 的 `_handlerMap[uriPath]!` 未命中即 Null check 崩 isolate（在线播放 FATAL）。
add_xianyu_just_audio_proxy_guard() {
    local Root="$1"
    local caches=("$XYM_TOOLS/pub-cache/git" "$(dirname "$Root")/.tools/pub-cache/git" "$Root/.tools/pub-cache/git")
    local f
    for f in "${caches[@]}"; do
        [ -d "$f" ] || continue
        find "$f" -maxdepth 1 -type d -name 'fluttertpc_just_audio-*' 2>/dev/null | while read -r d; do
            local target="$d/just_audio/lib/just_audio.dart"
            [ -f "$target" ] || continue
            python3 - "$target" <<'PYEOF'
import sys
p = sys.argv[1]
t = open(p, encoding='utf-8').read()
old = """      if (request.method == 'GET') {
        final uriPath = _requestKey(request.uri);
        final handler = _handlerMap[uriPath]!;
        handler(this, request);
      }
"""
if old not in t:
    sys.exit(0)
new = """      if (request.method == 'GET') {
        final uriPath = _requestKey(request.uri);
        final handler = _handlerMap[uriPath];
        if (handler == null) {
          // 播放器可能在切换源后仍用旧 key 重放请求（鸿蒙 AVPlayer 预加载/
          // 续传行为），未命中时返回 404 而非 Null check 崩掉 isolate。
          try {
            request.response.statusCode = HttpStatus.notFound;
            await request.response.close();
          } catch (_) {}
          return;
        }
        handler(this, request);
      }
"""
open(p, 'w', encoding='utf-8').write(t.replace(old, new))
print(f"[ohos-pub] patched just_audio proxy guard -> {p}")
PYEOF
        done
    done
}

# exit the ohos state. keep=1 (驻留态模型默认): release the mutex only, all
# ohos artifacts stay for DevEco/hvigor. keep=0: fully restore the android state.
exit_ohos_pub_state() {
    local Root="$1" keep="${2:-1}"
    rm -f "$Root/build/ohos/.pub-state-active"
    if [ "$keep" = "1" ]; then
        echo '[ohos-pub] released mutex; ohos dependency state kept for DevEco/hvigor'
        return 0
    fi
    local backup="$Root/build/ohos/pubspec.lock.android" lock="$Root/pubspec.lock"
    [ -f "$backup" ] && cp -f "$backup" "$lock"
    # package_config 同样要还原：残留的 ohos package_config 指向 git fork 源，
    # flutter 的依赖新鲜度检查不会触发重新 pub get，Android 构建会继续用 fork
    # 源码编译报 TargetPlatform.ohos 错。无快照时删除之，强制下次 pub get。
    local pcBackup="$Root/build/ohos/package_config.android.json" pc="$Root/.dart_tool/package_config.json"
    if [ -f "$pcBackup" ]; then
        cp -f "$pcBackup" "$pc"
    elif [ -f "$pc" ]; then
        rm -f "$pc"
        echo '[ohos-pub] package_config removed (will re-run pub get on next flutter command)'
    fi
    rm -f "$Root/pubspec_overrides.yaml"
    mkdir -p "$Root/build/ohos"
    printf 'android\n' > "$Root/build/ohos/.pub-state-current"
    echo '[ohos-pub] restored android dependency state (lock restored, overrides removed)'
}

# self-heal before an Android command: resident ohos state (or stale leftovers)
# → restore the android state. Returns 0 if a restore happened (caller must
# re-run official pub get), 1 if already clean.
restore_android_pub_state() {
    local Root="$1"
    local stateFile="$Root/build/ohos/.pub-state-current" overrides="$Root/pubspec_overrides.yaml"
    local state=""
    [ -f "$stateFile" ] && state=$(tr -d '[:space:]' < "$stateFile")
    if [ "$state" != "ohos" ] && [ ! -f "$overrides" ]; then return 1; fi
    local mutex="$Root/build/ohos/.pub-state-active"
    if [ -f "$mutex" ]; then
        local ownerPid
        ownerPid=$(head -1 "$mutex" 2>/dev/null | tr -dc '0-9')
        if [ -n "$ownerPid" ] && kill -0 "$ownerPid" 2>/dev/null; then
            echo "[ohos-pub] 鸿蒙依赖态被 PID $ownerPid 占用（另一场 ohos 构建进行中），无法还原 android 态。" >&2
            return 2
        fi
        rm -f "$mutex"
    fi
    exit_ohos_pub_state "$Root" 0
    return 0
}

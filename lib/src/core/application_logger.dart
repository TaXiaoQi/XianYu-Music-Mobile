import 'dart:async';
import 'dart:isolate' show ReceivePort, SendPort;
import 'dart:ui' show IsolateNameServer;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../core/json_safe.dart';
import '../i18n/i18n.dart';
import 'log_redaction.dart';

enum LogLevel {
  debug('debug'),
  info('info'),
  warn('warn'),
  error('error'),
  // 未捕获异常/平台异常专用：与普通错误分流，导出头单独统计
  fatal('fatal');

  const LogLevel(this.value);
  final String value;
}

class AppLogEntry {
  final String id;
  final int timestamp;
  final LogLevel level;
  final String category;
  final String message;

  const AppLogEntry({
    required this.id,
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'timestamp': timestamp,
    'level': level.value,
    'category': category,
    'message': message,
  };

  static AppLogEntry? fromJson(Map<String, dynamic> json) {
    final levelValue = jsonNullableString(json['level']);
    LogLevel? level;
    for (final l in LogLevel.values) {
      if (l.value == levelValue) {
        level = l;
        break;
      }
    }
    if (json['id'] is! String ||
        json['timestamp'] is! num ||
        level == null ||
        json['category'] is! String ||
        json['message'] is! String) {
      return null;
    }
    return AppLogEntry(
      id: jsonString(json['id']),
      timestamp: jsonInt(json['timestamp']),
      level: level,
      category: jsonString(json['category']),
      message: jsonString(json['message']),
    );
  }
}

const int kMaxAppLogEntries = 300;

class ApplicationLogManager extends StateNotifier<List<AppLogEntry>>
    implements AppLogSink {
  ApplicationLogManager() : super(const []);

  Timer? _persistDebounce;
  int _seq = 0;

  void bootstrap() {
    unawaited(guardFuture(_restore(), tag: 'application_logger:restore'));
  }

  @override
  void dispose() {
    _persistDebounce?.cancel();
    _persistDebounce = null;
    super.dispose();
  }

  bool get hasErrorLogs =>
      state.any((e) => e.level.index >= LogLevel.error.index);

  @override
  void log(LogLevel level, String category, String message) {
    // debug 级为开发期探针，生产构建不记录
    if (!kDebugMode && level == LogLevel.debug) return;
    category = redactLogText(category);
    message = redactLogText(message);
    // 同内容 fatal 高频合并：paint 期每帧崩溃（如 Image has been disposed）
    // 会以帧率连续打点，一次滑动 300 条 fatal 刷爆日志环并触发服务端限流。
    // 窗口内同 category+message 只记首条，窗口过期后的同消息记录累计条数
    if (level == LogLevel.fatal) {
      final key = '$category|$message';
      final last = _fatalDedup[key];
      final now = DateTime.now().millisecondsSinceEpoch;
      if (last != null && now - last.$1 < _fatalDedupWindowMs) {
        _fatalDedup[key] = (last.$1, last.$2 + 1);
        debugPrint(
          '[AppLog:fatal] [$category] $message (×${last.$2 + 1} suppressed)',
        );
        return;
      }
      final suppressed = last?.$2 ?? 0;
      _fatalDedup[key] = (now, 0);
      if (_fatalDedup.length > 32) {
        _fatalDedup.removeWhere((_, v) => now - v.$1 >= _fatalDedupWindowMs);
      }
      if (suppressed > 0) {
        message = '$message（前一窗口已抑制 $suppressed 条同源日志）';
      }
    }
    _seq++;
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = AppLogEntry(
      id: '${now}_$_seq',
      timestamp: now,
      level: level,
      category: category,
      message: message,
    );
    // 构建期（persistentCallbacks 含 build/layout/paint）同步写 state 会
    // 触发 Riverpod「widget tree 构建中修改 provider」断言红屏——三键导航
    // 的预测返回链路在构建/导航同步段经 didPush/didPop 等打点即命中。
    // 推迟到帧末补记：条目时序不变，仅落盘与通知延后半帧。
    // 测试/纯 Dart 环境可能尚未初始化 WidgetsBinding：此时不访问
    // SchedulerBinding.instance（会抛 Binding 未初始化），直接更新内存日志。
    SchedulerPhase? schedulerPhase;
    try {
      schedulerPhase = SchedulerBinding.instance.schedulerPhase;
    } catch (_) {
      schedulerPhase = null;
    }
    if (schedulerPhase == SchedulerPhase.persistentCallbacks) {
      debugPrint('[AppLog:${level.value}] [$category] $message (deferred)');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        state = _appendAndTrim(state, entry);
        _schedulePersist();
      });
      return;
    }
    state = _appendAndTrim(state, entry);
    debugPrint('[AppLog:${level.value}] [$category] $message');
    _schedulePersist();
  }

  void debug(String category, String m) => log(LogLevel.debug, category, m);
  void info(String category, String m) => log(LogLevel.info, category, m);
  void warn(String category, String m) => log(LogLevel.warn, category, m);
  void error(String category, String m) => log(LogLevel.error, category, m);
  void fatal(String category, String m) => log(LogLevel.fatal, category, m);

  // 同源 fatal 去重窗口与状态（category|message → (首条时间, 已抑制条数)）
  static const int _fatalDedupWindowMs = 5000;
  final Map<String, (int, int)> _fatalDedup = {};

  static List<AppLogEntry> _appendAndTrim(
    List<AppLogEntry> current,
    AppLogEntry entry,
  ) {
    final result = <AppLogEntry>[...current, entry];
    if (result.length <= kMaxAppLogEntries) return result;
    return result.sublist(result.length - kMaxAppLogEntries);
  }

  static List<AppLogEntry> _retain(List<AppLogEntry> source) {
    if (source.length <= kMaxAppLogEntries) return List.of(source);
    return source.sublist(source.length - kMaxAppLogEntries);
  }

  void clear() {
    state = const [];
    _schedulePersist();
  }

  bool get _inFlutterTest => Platform.environment.containsKey('FLUTTER_TEST');

  /// 800ms debounce 落盘。flutter test 环境下直接落盘且不起 Timer：
  /// 单例 ApplicationLogManager 跨测试存活，遗留的 debounce Timer 会
  /// 触发 testWidgets 的「A Timer is still pending」断言并挂死全量套件
  /// （theme_package_import_test 此前即因此大面积 Pending timers）。
  /// 测试需要等待落盘完成时用 [flushPersistForTest]。
  void _schedulePersist() {
    _persistDebounce?.cancel();
    _persistDebounce = null;
    if (_inFlutterTest) {
      unawaited(guardFuture(_persist(), tag: 'application_logger:persist'));
      return;
    }
    _persistDebounce = Timer(const Duration(milliseconds: 800), _persist);
  }

  /// 测试钩子：等待挂起的落盘完成（生产为 debounce，测试为直落）。
  Future<void> flushPersistForTest() async {
    final t = _persistDebounce;
    if (t != null) {
      t.cancel();
      _persistDebounce = null;
      unawaited(guardFuture(_persist(), tag: 'application_logger:persist'));
    }
    // _persist 内部 try/catch 吞异常，不会抛出；等待一轮微任务即可
    await Future<void>.delayed(Duration.zero);
  }

  Future<File> get _storageFile async {
    try {
      final dir = await getApplicationSupportDirectory();
      return File(p.join(dir.path, 'xianyu_application_logs.json'));
    } catch (_) {
      final dir = await getApplicationDocumentsDirectory();
      return File(p.join(dir.path, 'xianyu_application_logs.json'));
    }
  }

  Future<void> _restore() async {
    try {
      final file = await _storageFile;
      if (!await file.exists()) return;
      final text = await file.readAsString();
      final entries = jsonMapList(jsonDecode(text))
          .map(AppLogEntry.fromJson)
          .whereType<AppLogEntry>()
          .map(
            (e) => AppLogEntry(
              id: e.id,
              timestamp: e.timestamp,
              level: e.level,
              category: redactLogText(e.category),
              message: redactLogText(e.message),
            ),
          )
          .toList();
      if (entries.isEmpty) return;
      state = _retain([...entries, ...state]);
      _schedulePersist();
    } catch (e) {
      debugPrint('application_logger 忽略异常: $e');
    }
  }

  Future<void> _persist() async {
    try {
      final file = await _storageFile;
      await file.writeAsString(
        jsonEncode(state.map((e) => e.toJson()).toList()),
        flush: true,
      );
    } catch (e) {
      debugPrint('application_logger 忽略异常: $e');
    }
  }

  String formatExport({required bool onlyErrors}) {
    final selected = onlyErrors
        ? state.where((e) => e.level.index >= LogLevel.error.index).toList()
        : state;
    final counts = <LogLevel, int>{for (final l in LogLevel.values) l: 0};
    for (final e in state) {
      counts[e.level] = (counts[e.level] ?? 0) + 1;
    }
    final fatalCount = counts[LogLevel.fatal]!;
    final errorCount = counts[LogLevel.error]!;
    final headline = fatalCount > 0
        ? '检测到 $fatalCount 条致命崩溃'
              '${errorCount > 0 ? '、$errorCount 条错误日志' : ''}'
        : errorCount > 0
        ? '检测到 $errorCount 条错误日志'
        : counts[LogLevel.warn]! > 0
        ? '检测到 ${counts[LogLevel.warn]} 条警告日志'
        : tr('未发现明显异常');
    final buffer = StringBuffer()
      ..writeln(tr('弦予音乐调试日志'))
      ..writeln('导出范围：${onlyErrors ? '错误日志' : '全部日志'}')
      ..writeln('导出时间：${DateTime.now().toIso8601String()}')
      ..writeln('日志数量：${selected.length}')
      ..writeln('自动分析：$headline')
      ..writeln(
        '日志级别：debug=${counts[LogLevel.debug]} info=${counts[LogLevel.info]} '
        'warn=${counts[LogLevel.warn]} error=$errorCount fatal=$fatalCount',
      )
      ..writeln('');
    for (final e in selected) {
      buffer.writeln(
        // 本地时间（与导出时间一致）；带 isUtc 会输出 UTC 并带 Z 后缀，
        // 看起来像晚 8 小时，排查问题时易误判时段
        '[${DateTime.fromMillisecondsSinceEpoch(e.timestamp).toIso8601String()}] '
        '[${e.level.value.toUpperCase()}] [${e.category}] ${e.message}',
      );
    }
    return buffer.toString().trimRight();
  }
}

/// 统一日志落点接口：由应用入口把 provider 容器中的唯一 logger 绑定进来。
abstract interface class AppLogSink {
  void log(LogLevel level, String category, String message);
}

/// 全局日志静态门面：
/// - 不持有独立日志状态，只转发到 `bind` 注入的 provider 实例；
/// - 支持 [runWithSink] 在 Zone 内临时覆盖，便于并行/隔离测试；
/// - 未绑定 sink 的次 isolate（compute/后台 Isolate）会自动经
///   [IsolateNameServer] 把日志转发回主 isolate 的绑定实例。
class AppLog {
  static const String _isolateForwardPortName = 'xianyu.app.log.v1';
  static const Object _zoneSinkKey = #xianyuAppLogSink;
  static AppLogSink? _sink;
  static ReceivePort? _forwardPort;
  static StreamSubscription<dynamic>? _forwardSub;

  static void bind(AppLogSink sink) {
    _sink = sink;
    _ensureForwardReceiver();
  }

  static void unbind() {
    _sink = null;
    _forwardSub?.cancel();
    _forwardSub = null;
    final port = _forwardPort;
    _forwardPort = null;
    if (port != null) {
      try {
        IsolateNameServer.removePortNameMapping(_isolateForwardPortName);
      } catch (e) {
        debugPrint('application_logger 移除端口映射失败: $e');
      }
      port.close();
    }
  }

  /// 在 [Zone] 内临时使用指定 sink，不修改全局绑定。
  static R runWithSink<R>(AppLogSink sink, R Function() body) {
    return runZoned(body, zoneValues: {_zoneSinkKey: sink});
  }

  static bool get isBound =>
      _sink != null || Zone.current[_zoneSinkKey] is AppLogSink;

  static void _ensureForwardReceiver() {
    if (_forwardPort != null) return;
    try {
      final port = ReceivePort();
      if (!IsolateNameServer.registerPortWithName(
        port.sendPort,
        _isolateForwardPortName,
      )) {
        port.close();
        return;
      }
      _forwardPort = port;
      _forwardSub = port.listen(_onForwardMessage);
    } catch (_) {
      // 部分纯 Dart VM 测试宿主不提供 dart:ui native isolate name server。
    }
  }

  static void _onForwardMessage(Object? message) {
    if (message is! List || message.length != 3) return;
    final index = message[0];
    final category = message[1];
    final msg = message[2];
    if (index is! int ||
        index < 0 ||
        index >= LogLevel.values.length ||
        category is! String ||
        msg is! String) {
      return;
    }
    _sink?.log(
      LogLevel.values[index],
      redactLogText(category),
      redactLogText(msg),
    );
  }

  static void _write(LogLevel level, String category, String message) {
    category = redactLogText(category);
    message = redactLogText(message);
    final zoneSink = Zone.current[_zoneSinkKey];
    if (zoneSink is AppLogSink) {
      zoneSink.log(level, category, message);
      return;
    }
    final sink = _sink;
    if (sink != null) {
      sink.log(level, category, message);
      return;
    }
    _forwardToMainIsolate(level, category, message);
  }

  static void _forwardToMainIsolate(
    LogLevel level,
    String category,
    String message,
  ) {
    try {
      final SendPort? port = IsolateNameServer.lookupPortByName(
        _isolateForwardPortName,
      );
      port?.send([level.index, category, message]);
    } catch (_) {
      // 无 Flutter 引擎（纯 Dart VM）或未绑定时静默丢弃。
    }
  }

  static void debug(String category, String m) =>
      _write(LogLevel.debug, category, m);
  static void info(String category, String m) =>
      _write(LogLevel.info, category, m);
  static void warn(String category, String m) =>
      _write(LogLevel.warn, category, m);
  static void error(String category, String m) =>
      _write(LogLevel.error, category, m);
  static void fatal(String category, String m) =>
      _write(LogLevel.fatal, category, m);
}

final applicationLogsProvider =
    StateNotifierProvider<ApplicationLogManager, List<AppLogEntry>>(
      (ref) => ApplicationLogManager(),
    );

/// 转场窗口帧耗时监测：push/pop 开始时开启一段采样窗口，逐帧收集
/// FrameTiming（build/raster 毫秒），超标帧单独打点，窗口结束打汇总——
/// 用于对比「我的→设置」与「设置→详情」两类转场的掉帧幅度与时刻
class PerfFrameMonitor {
  static const int _windowMs = 1600;
  static const double _jankTotalMs = 20;

  static String? _scene;
  static int _frames = 0;
  static int _jank = 0;
  static double _maxBuild = 0;
  static double _maxRaster = 0;
  static bool _installed = false;

  static void _ensureInstalled() {
    if (_installed) return;
    _installed = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static void begin(String scene) {
    if (!kDebugMode) return;
    _ensureInstalled();
    _scene = scene;
    _frames = 0;
    _jank = 0;
    _maxBuild = 0;
    _maxRaster = 0;
    // 窗口结束由 Timer 定界：页面完全静止时无帧回调，靠这里兜底打汇总
    Timer(const Duration(milliseconds: _windowMs + 60), () => _flush(scene));
  }

  static void _onTimings(List<FrameTiming> timings) {
    final scene = _scene;
    if (scene == null) return;
    for (final t in timings) {
      final build = t.buildDuration.inMicroseconds / 1000.0;
      final raster = t.rasterDuration.inMicroseconds / 1000.0;
      final total = t.totalSpan.inMilliseconds;
      _frames++;
      if (build > _maxBuild) _maxBuild = build;
      if (raster > _maxRaster) _maxRaster = raster;
      // 超标帧单独打点；分布级排查时可临时改为全帧打点（f 前缀）
      if (total > _jankTotalMs) {
        _jank++;
        AppLog.debug(
          'perf',
          '[$scene] jank total=${total}ms '
              'build=${build.toStringAsFixed(1)} '
              'raster=${raster.toStringAsFixed(1)}',
        );
      }
    }
  }

  static void _flush(String scene) {
    // 已被新窗口接管（连续 push/pop）时让位，不打陈旧汇总
    if (_scene != scene) return;
    AppLog.debug(
      'perf',
      '[$scene] window=${_windowMs}ms frames=$_frames jank=$_jank '
          'maxBuild=${_maxBuild.toStringAsFixed(1)}ms '
          'maxRaster=${_maxRaster.toStringAsFixed(1)}ms',
    );
    _scene = null;
  }
}

class AppLogRouteObserver extends NavigatorObserver {
  String _name(Route<dynamic>? route) =>
      route?.settings.name ?? route.runtimeType.toString();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.debug('route', 'push ${_name(route)}');
    PerfFrameMonitor.begin('push:${_name(route)}');
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.debug('route', 'pop ${_name(route)}');
    PerfFrameMonitor.begin('pop:${_name(route)}');
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.debug('route', 'remove ${_name(route)}');
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    AppLog.debug('route', 'replace ${_name(oldRoute)} -> ${_name(newRoute)}');
  }
}

class AppLogLifecycleObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLog.debug('lifecycle', '应用状态 -> ${state.name}');
  }
}

class AppLogBackGestureObserver with WidgetsBindingObserver {
  static bool _pulledNativeStatus = false;

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    // 手势开始的详情由 detector 的 claim 日志覆盖（非认领路径 decline 也有
    // 记录），这里不再重复打点；保留首次拉取原生状态的诊断动作
    if (!_pulledNativeStatus) {
      _pulledNativeStatus = true;
      BackGestureNativeBridge.pull();
    }
    return false;
  }
}

class BackGestureNativeBridge {
  BackGestureNativeBridge._();

  static const MethodChannel _channel = MethodChannel('xianyu/backgesture');

  static void init() {
    // 原生逐帧 event 不再逐条入日志（健康 ROM 上每手势会刷几十条，纯垃圾）；
    // 合成进度的关键节点由 detector 的 claim/synth engage/commit 日志覆盖。
    // pull 保留：一次性确认原生观察者注册状态
    pull();
  }

  static void pull() {
    _channel
        .invokeMethod<String>('pull')
        .then((status) {
          if (status != null) AppLog.debug('backgesture', status);
        })
        .catchError((Object e) {
          AppLog.debug('backgesture', 'pull failed: $e');
        });
  }
}

/// 统一保护 intentionally fire-and-forget 的 Future：
/// 捕获异步异常并写入日志，避免 unawaited 导致未处理异常/静默失败。
Future<void> guardFuture(Object? future, {String tag = 'async'}) async {
  try {
    if (future is Future) await future;
  } catch (e, st) {
    AppLog.error('async', '$tag 未处理异常: $e');
    AppLog.debug(
      'async',
      '$tag stack: ${st.toString().split('\n').take(4).join(' | ')}',
    );
  }
}

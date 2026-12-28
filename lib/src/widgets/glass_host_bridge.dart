import 'package:liquid_droplet_glass/liquid_droplet_glass.dart' show LiquidGlassHost, LiquidGlassBackdropStore;
import '../ui/blur_budget.dart';
import '../ui/glass_settings.dart';
import 'liquid_wave.dart';
import 'chrome_glass_frame.dart';

/// Wire host ValueNotifiers, snapshots and capture callbacks into the public
/// liquid_droplet_glass renderer once before runApp.
bool _hostConfigured = false;

void configureLiquidGlassHost() {
  final h = LiquidGlassHost.instance;
  if (_hostConfigured) return;
  _hostConfigured = true;
  h.globalIsDragging = globalIsDragging;
  h.globalIsScrolling = globalIsScrolling;
  h.globalIsTabSwitching = globalIsTabSwitching;
  h.globalIsTransitioning = globalIsTransitioning;
  h.globalModalOpen = globalModalOpen;
  h.globalScrollTick = globalScrollTick;
  h.globalScrollOffset = globalScrollOffset;
  h.globalSnapshotReady = globalSnapshotReady;
  h.chromeGlassFrame = chromeGlassFrame;
  h.globalGlassSnapshotGetter = () => globalGlassSnapshot;
  h.globalGlassSnapshotDprGetter = () => globalGlassSnapshotDpr;
  h.onRegisterChromeFace = registerChromeFace;
  h.onUnregisterChromeFace = unregisterChromeFace;
  h.onChromeFaceStaticOrigin = chromeFaceStaticOrigin;
  h.onCaptureRegionSync = captureRegionSync;
  // 纯页面内容边界（不含顶/底栏玻璃、搜索框文字与 mini 条）：杜绝玻璃把自身
  // 文字烘进快照并折射成竖条纹形成自反馈
  LiquidGlassBackdropStore.instance.start(
      () => dropletPageCaptureKey.currentContext);
  chromeGlassFrame.addListener(LiquidGlassBackdropStore.instance.scheduleRefresh);
  globalScrollTick.addListener(LiquidGlassBackdropStore.instance.scheduleRefresh);
}

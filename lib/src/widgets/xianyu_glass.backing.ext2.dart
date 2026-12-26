part of 'xianyu_glass.dart';

extension RenderLiquidBackingPart2 on RenderLiquidBacking {
  void _paintLive(
    PaintingContext context,
    Offset offset, {
    BackingOverlayCallback? overlay,
  }) {
    if (!attached) return;
    final dpr = _devicePixelRatio;
    final screen = _screenSize;

    final globalPos = localToGlobal(Offset.zero);
    // 采样原点用真实视图 dpr：localToGlobal 已包含 FittedBox 缩放，
    // backdrop 纹理是真实物理分辨率——用缩放 dpr 会双重缩放，偏移随
    // 坐标距离线性放大
    final glassOrigin = Offset(
      globalPos.dx * _viewDpr,
      globalPos.dy * _viewDpr,
    );
    // 面尺寸在 FittedBox 内的逻辑值，物理尺寸 = 逻辑 × 缩放 dpr
    final glassSize = Size(size.width * dpr, size.height * dpr);

    final bg = _backgroundColor;

    // 转场窗口 blur 层静默：BackdropFilter 采样在合成期逐帧重执行，
    // 转场动画每帧 backdrop 变化 = 每帧全量 blur（设置页 3 个新液态
    // 实例的兜底 blur+chrome 条兜底不可用面，是「我的→设置」push 转
    // 场中段 raster 卡主源；毛玻璃链路有 blurBudget 转场降级而此处
    // 恒全量，同场景毛玻璃流畅液态掉帧即此差异）。动画中 blur+tint
    // 与半透明 tint 平涂不可分辨，降级为纯 tint；落定沿
    // _onTransitionBlurSync 重绘自动恢复。chromeFrame 实例已在 paint
    // 入口走缓存帧裁剪，不进此路径
    final targetSigma = _blurSigma;
    final skipBlur = !_liveUseShader || targetSigma <= 0.05;

    // 转场静默窗口的快照模式：整屏合成帧（chrome_glass_frame 静默沿抓取，
    // 含上一稳态的玻璃外观与模糊背板）替代 live backdrop——转场期
    // ImageFilter.shader 的 backdrop 采样在部分 Impeller 设备上失效（整段
    // 色块），此前降级为纯 tint 平涂 =「转场掉玻璃效果」；快照模式下
    // shader 改采静态纹理（uSnapOn=1，BiliPai 转场快照模糊同构），液态
    // 折射照常输出、内容定格在切页前，合成期零 backdrop 依赖
    final snapImage = skipBlur ? globalGlassSnapshot : null;
    final snapshotMode =
        snapImage != null &&
        !_solidOnly &&
        globalGlassSnapshotDpr == _viewDpr &&
        (iconSamplerPlaceholder != null || _dropletLens?.iconImage != null);

    final forceFresh = _freshBackdrop || globalIsDragging.value;
    _cachedBlurFilter = forceFresh
        ? cheapBackdropBlurFresh(targetSigma, downscale: 2)
        : (_cachedBlurFilter != null && _cachedBlurSigma == targetSigma
              ? _cachedBlurFilter!
              : cheapBackdropBlur(targetSigma, downscale: 2));
    _cachedBlurSigma = targetSigma;
    final BackdropFilterLayer? blurLayer;
    if (skipBlur) {
      _blurHandle.layer = null;
      blurLayer = null;
    } else {
      // retained 层复用（RenderAnimatedOpacity 同款官方模式）：层实例跨
      // 帧保活，sigma 未变时不新建——此前每 paint new BackdropFilterLayer
      // 迫使引擎逐帧重建该子树；复用后仅 filter 引用更新，合成器沿用
      // 同一层的采样缓存。sigma 变化/上一帧被静默摘除时才重建
      var layer = _blurHandle.layer;
      if (layer == null || _cachedBlurSigma != targetSigma) {
        layer = BackdropFilterLayer();
      }
      layer.filter = _cachedBlurFilter!;
      _blurHandle.layer = layer;
      blurLayer = layer;
    }

    // 与 shader SDF/rim/内容裁剪四方同款：超椭圆连续曲率。胶囊指数取
    // n=2（退化圆），非胶囊恒 2.2（与 appSquirclePath 同公式，见
    // squircle.dart 的曲率标定注释）
    final shortest = math.min(size.width, size.height);
    // 胶囊/超大半径钳到半短边再传 shader（复刻旧 RRect 自动钳制语义）：
    // radius 999 原值传给 SDF 会让零线远在玻璃外（sd≈-2.8k），折射带
    // 整圈失效——「液态感消失」；钳到半短边后 SDF 恰为 stadium，边带
    // 折射在胶囊上恢复生效
    final effRadius = math.min(_radius, shortest / 2);
    final squircleN = effRadius >= shortest / 2 - 0.5 ? 2.0 : 2.2;
    final clipPath = squircleGlassPath(Offset.zero & size, _radius);

    final a = bg.a;
    final refractPx =
        math.min(_refract, math.min(size.width, size.height) * 0.375) * dpr;
    // 转场中降级为纯 blur（毛玻璃路径）：转场动画里 ImageFilter.shader
    // 的 backdrop 采样在部分设备/Impeller 上失效——毛玻璃同场景正常、
    // 液态玻璃整段色块。合成期会拿 retained 的旧 shader 层持续产出坏帧，
    // 所以必须由 _onTransitionBlurSync 在边沿重绘换层。
    // 未验证实例（_solidOnly）一律禁 shader：backdrop 未经烘焙确认，
    // 裸采样有闪黑风险；纯 blur（毛玻璃路径）无此风险——不透明实底
    // 兜底由此替换为 blur+tint 兜底，首烘完成后才启用液态 shader。
    // 占位图未就绪时同样禁 shader：ImageFilter.shader 校验要求采样器 1
    // 已绑定（占位图失败会抛 "missing a sampler uniform"），回退纯 blur
    final useShader =
        _liveUseShader &&
        !_solidOnly &&
        (iconSamplerPlaceholder != null || _dropletLens?.iconImage != null);
    // 首烘渐显：boot=0 时液态参数归零、观感与兜底 blur+tint 一致，
    // 1.0 为完整液态；平面 tint 以 (1-boot) 反向退场与 shader 内 tint
    // 接力（总 tint 恒定），折射/高光/边缘平滑浮现——替代烘焙完成的
    // 下一帧突变。不可用 opacity 包 shader：saveLayer 内采样黑底
    final boot = _bootBlend;
    // 水滴透镜 uniform：快照几何为逻辑屏幕坐标（与 glassOrigin 同一
    // localToGlobal 坐标系），乘 viewDpr 转物理像素；深度/边带随首烘
    // boot 渐显。null 时 radius=0 → shader 透镜关闭，其余实例不受影响
    final lens = _dropletLens;
    final lensCx = (lens?.center.dx ?? 0.0) * _viewDpr;
    final lensCy = (lens?.center.dy ?? 0.0) * _viewDpr;
    final lensR = (lens?.radius ?? 0.0) * _viewDpr;
    final lensDepth = (lens?.depth ?? 0.0) * boot;
    final lensBand = (lens?.band ?? 0.0) * _viewDpr * boot;
    final lensRefract = (lens?.refract ?? 0.0) * _viewDpr * boot;
    final lensChroma = lens?.chroma ?? 0.0;
    // 快照模式走非 backdrop 的 ImageFilterLayer：shader 不采样 backdrop
    // （uSnapTex 全屏快照），合成期不再物化 backdrop 纹理——静默窗口
    // 的逐实例 backdrop 采样成本同布归零；uImage 绑定 child 层内容但
    // 快照分支不读它
    final ContainerLayer? shaderLayer;
    if (useShader || snapshotMode) {
      _shader
        // 全屏物理尺寸用真实视图 dpr（backdrop 纹理的真实分辨率）
        ..setFloat(0, screen.width * _viewDpr)
        ..setFloat(1, screen.height * _viewDpr)
        ..setFloat(2, globalScrollOffset.value)
        ..setFloat(3, refractPx * boot)
        ..setFloat(4, _chroma)
        ..setFloat(5, 0.0)
        ..setFloat(6, bg.r * a * boot)
        ..setFloat(7, bg.g * a * boot)
        ..setFloat(8, bg.b * a * boot)
        ..setFloat(9, a * boot)
        ..setFloat(10, _specular * boot)
        ..setFloat(11, effRadius * dpr)
        ..setFloat(12, glassOrigin.dx)
        ..setFloat(13, glassOrigin.dy)
        ..setFloat(14, glassSize.width)
        ..setFloat(15, glassSize.height)
        ..setFloat(
          16,
          math.min(_edgeAmount, math.min(size.width, size.height) * 0.42) *
              dpr *
              boot,
        )
        ..setFloat(17, 1.0 + (_saturation - 1.0) * boot)
        ..setFloat(18, _depthEffect * boot)
        ..setFloat(19, 0.0)
        ..setFloat(20, squircleN.toDouble())
        // 水滴透镜（槽 21-27，见 xianyu_liquid.frag）
        ..setFloat(21, lensCx)
        ..setFloat(22, lensCy)
        ..setFloat(23, lensR)
        ..setFloat(24, lensDepth)
        ..setFloat(25, lensBand)
        ..setFloat(26, lensRefract)
        ..setFloat(27, lensChroma)
        // 栏内容捕获纹理（槽 28-32，采样器 1）：Xianyu tabsBackdrop 等价
        // 物，透镜折射「整个底部栏」的图标供给。逻辑屏幕坐标统一乘 viewDpr
        ..setFloat(
          28,
          lens != null && lens.iconImage != null && lens.iconSize.width > 0
              ? 1.0
              : 0.0,
        )
        ..setFloat(29, (lens?.iconOrigin.dx ?? 0.0) * _viewDpr)
        ..setFloat(30, (lens?.iconOrigin.dy ?? 0.0) * _viewDpr)
        ..setFloat(31, (lens?.iconSize.width ?? 0.0) * _viewDpr)
        ..setFloat(32, (lens?.iconSize.height ?? 0.0) * _viewDpr)
        // 槽 35 tint 动态反色：栏面壳走 uBackgroundColor 栏面 tint，恒关
        ..setFloat(35, 0.0)
        // 槽 47 快照模式开关（转场静默窗口：uImage 改读采样器 3 的整屏
        // 合成快照，见 xianyu_liquid.frag tapRGB 分支）
        ..setFloat(47, snapshotMode ? 1.0 : 0.0);
      // 释放竞态守卫：透镜纹理（栏内容捕获/快照图）替换后旧图两帧延迟
      // 释放，极端时序下 paint 仍持已释放引用——debug 下 setImageSampler
      // 断言「Image has been disposed」（painting.dart 6490，真机点击
      // 换页 toast）。绑定前逐个校验，disposed 视同缺失走兜底链
      ui.Image? alive(ui.Image? img) => imageAlive(img) ? img : null;
      // 采样器 1 永久绑定：引擎 ValidateImageFilter 要求索引 ≥1 的采样器
      // 非 null（索引 0 由引擎绑 backdrop），纹理未捕获时绑占位图；
      // uIconOn 只认真实图标纹理，占位图不会被采样
      final hasIconTex =
          lens != null &&
          alive(lens.iconImage) != null &&
          lens.iconSize.width > 0;
      // 兜底纹理链：占位图缺失（预热失败）时回退栏内容捕获图——
      // useShader/snapshotMode 守卫通过时本链恒非 null。若直接
      // 用可空的 iconSamplerPlaceholder，槽 2/3 会漏绑，引擎
      // ValidateImageFilter 每帧抛 "missing a sampler uniform"（真机
      // 红屏：mini 条/底栏玻璃面整块报错）
      final fallbackTex =
          alive(iconSamplerPlaceholder) ?? alive(_dropletLens?.iconImage);
      final iconTex = hasIconTex ? lens.iconImage : fallbackTex;
      if (iconTex != null) {
        _shader.setImageSampler(1, iconTex);
      }
      // 采样器 2（页面原始内容纹理）：栏面壳实例不喂页面纹理（槽 37-41
      // 保持默认 0 = uPageOn 关），仅绑占位图满足引擎校验
      if (fallbackTex != null) {
        _shader.setImageSampler(2, fallbackTex);
      }
      // 采样器 3（整屏合成快照）：快照模式下的折射背板。所有已声明采样
      // 器在两种模式下都必须非 null（引擎 ValidateImageFilter），快照
      // 缺失时绑兜底纹理（uSnapOn=0 不会采样）
      final snapTex = snapshotMode ? snapImage : fallbackTex;
      if (snapTex != null) {
        _shader.setImageSampler(3, snapTex);
      }
      if (snapshotMode) {
        // 快照模式：非 backdrop 的 ImageFilterLayer——shader 只读采样
        // 器 3（整屏快照），合成期零 backdrop 物化；uImage（child 层）
        // 不参与采样。同时清掉 live 的 BackdropFilterLayer（retained
        // 残留会在合成期持续物化 backdrop）
        _shaderHandle.layer = null;
        _snapShaderHandle.layer =
            (_snapShaderHandle.layer ?? ImageFilterLayer())
              ..imageFilter = ui.ImageFilter.shader(_shader);
        shaderLayer = _snapShaderHandle.layer;
      } else {
        _snapShaderHandle.layer = null;
        shaderLayer = _shaderHandle.layer =
            (_shaderHandle.layer ?? BackdropFilterLayer())
              ..filter = ui.ImageFilter.shader(_shader);
      }
    } else {
      _shaderHandle.layer = null;
      _snapShaderHandle.layer = null;
      shaderLayer = null;
    }
    _clipHandle.layer = context.pushClipPath(
      needsCompositing,
      offset,
      Offset.zero & size,
      clipPath,
      (context, offset) {
        if (forceFresh) {
          final parity = (uiTime * 1000).toInt().isEven;
          context.canvas.drawRect(
            offset.translate(size.width / 2, size.height / 2) &
                const Size(1, 1),
            Paint()
              ..color = (parity ? Colors.black : Colors.white).withValues(
                alpha: 1 / 255,
              ),
          );
        }
        void paintFlatTint(PaintingContext context, Offset offset) {
          // 兜底面 tint：未验证实例全强度（shader 关闭，boot 不参与）；
          // 首烘渐显期以 (1-boot) 反向退场，与 shader 内 tint 接力使
          // 总 tint 恒定；已烘焙实例的非渐显态不画（与原行为一致）。
          // 转场静默窗口：纯 tint 平涂补位；快照模式下 shader 已输出
          // 玻璃面（底色混合在 shader 内），平涂归零——液态观感保持
          final flatTint = skipBlur
              ? (snapshotMode ? 0.0 : 1.0)
              : (_solidOnly ? 1.0 : (useShader ? 1.0 - boot : 0.0));
          if (flatTint > 0.001) {
            context.canvas.drawRect(
              offset & size,
              Paint()
                ..color = _backgroundColor.withValues(
                  alpha: _backgroundColor.a * flatTint,
                ),
            );
          }
        }

        if (blurLayer != null) {
          context.pushLayer(blurLayer, paintFlatTint, offset);
        } else {
          paintFlatTint(context, offset);
        }
        if (shaderLayer != null) {
          context.pushLayer(shaderLayer, (context, offset) {}, offset);
        }
        overlay?.call(context, offset);
      },
    );
  }
}

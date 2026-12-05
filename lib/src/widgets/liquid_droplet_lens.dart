/// 应用侧水滴公共类垫片：实现已抽至独立效果库
/// `liquid_droplet_glass`（path 依赖，../liquid_droplet_glass），本文件
/// 仅做转发与旧名兼容，应用代码不改 import 路径。
library;

import 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show DropletHoleClip, LiquidGlassSurface;

export 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show
        DropletContentCapture,
        DropletEdgePainter,
        DropletTexture,
        LiquidDropletLens,
        ensureSamplerPlaceholder;

/// 旧名兼容：顶栏孔裁剪
typedef TabDropletHoleClip = DropletHoleClip;

/// 旧名兼容：液态玻璃面（mini 条壳路径/底栏树内降级路径）
typedef LiveLiquidSurface = LiquidGlassSurface;

// Mobile 液态玻璃入口：全部液态面板、水滴及底层渲染实现已收口至公开库
// [liquid_droplet_glass]（公开库包内 `XianyuGlass` / `RenderLiquidBacking`）。
// 此处仅做转发以兼容现有 20 处 import，不改任何业务调用签名。
export 'package:liquid_droplet_glass/liquid_droplet_glass.dart'
    show
        XianyuGlass,
        GlassDropletLens,
        NavDropletTabTexture,
        navDropletTabTexture,
        navDropletPageTexture,
        ensureIconSamplerPlaceholder,
        iconSamplerPlaceholder,
        squircleGlassPath,
        liquidGlassShell,
        DropletTexture,
        RenderLiquidBacking;

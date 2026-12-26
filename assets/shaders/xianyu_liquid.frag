// BiliPai 液态玻璃背景着色器。
//
// 与 BiliPai 的 LiquidGlassShader.kt（AGSL）逐行对齐：底栏玻璃 = 轻模糊
// （BiliPai 中档 backdropBlurRadius 仅 4px，由 Dart 侧 compose 的 outer 真高
// 斯承担）+ **边缘 24px 边带内的 SDF 透镜折射**（circleMap 圆弧衰减、SDF
// 外向梯度、向内采样——BiliPai 传负 refractionAmount，边缘往里压）+
// 半透明底色 + 饱和度增益。没有全表面波浪（BiliPai 的
// contentDistortion 默认关闭）、没有 rim/meniscus 高光、shell 无色差
// （"Miuix keeps the shell achromatic"）。
//
// 通过 BackdropFilterLayer + ImageFilter.shader 绑定：着色器第一个 sampler2D
// （uImage）由引擎绑定到该玻璃表面下方的实时背景；FlutterFragCoord() 为
// 屏幕空间物理像素、Y 向下。
//
// 注意：ImageFilter.shader 要求第一个 uniform 为 vec2（uSize，宿主/引擎设为
// 背景纹理物理尺寸），且至少一个 sampler2D 作为输入。

#include <flutter/runtime_effect.glsl>

precision highp float;

// ── Metal buffer 上限修复（iOS 不显示水滴/巨卡的根因）──────────────────
// Flutter 把每个非 sampler uniform 转成一个 Metal buffer：本 shader 原本
// 33 个散装 uniform，槽位落到 buffer(32) > Metal fragment 上限 30，
// Impeller 编译失败并每帧重试刷错（水滴不渲染 + 巨卡，iOS 27.2 模拟器
// 实录）。Android GL/Vulkan 无此上限所以一直正常。
// 修法：按 float 槽位顺序打包成 vec4（1×vec2 + 10×vec4 + 1×float = 12 个
// uniform），Dart 侧 setFloat 的槽位序号 0-42 逐位不变，shader 语义不变。
// 注意：ImageFilter.shader 要求第一个 uniform 必须是 vec2 uSize，故槽 0-1
// 保持独立 vec2 不并入打包。

// 槽 0-1：uSize —— 背景纹理物理尺寸（全屏），ImageFilter.shader 要求首 uniform 为 vec2。
uniform vec2 uSize;
// 槽 2-5：x=uScrollOffset（槽位保留，滚动耦合波浪默认关闭）、y=uRefract
//（透镜边缘最大位移，物理像素，Dart 侧已乘 dpr）、z=uChroma（色差强度，
// BiliPai shell 无色差恒 0）、w=uBlurSigma（槽位保留，主体模糊由 compose
// outer 真高斯承担）。
uniform vec4 uP0;
// 槽 6-9：预乘半透明底色（BiliPai surfaceAlpha 0.40 + 白 overlay 的等效物）。
uniform vec4 uBackgroundColor;
// 槽 10-13：x=uSpecular（槽位保留，BiliPai 无 rim 高光）、y=uRadius
//（圆角半径，物理像素，胶囊取短边一半）、zw=uGlassOrigin（玻璃表面左上
// 角屏幕物理像素）。
uniform vec4 uP2;
// 槽 14-17：xy=uGlassSize（玻璃表面物理像素尺寸）、z=uEdgeAmount（边带
// 厚度物理像素，BiliPai refractionHeight 中档 24px）、w=uSaturation
//（饱和度增益，BiliPai 中档 1.5）。
uniform vec4 uP3;
// 槽 18-21：x=uDepthEffect（径向深度效应，水滴专用，见原注释）、
// y=uTime（持续涟漪时间占位，槽位保留防剔除错位）、z=uSquircleN（连续
// 曲率指数，胶囊/圆形 2.0、非胶囊 2.2）、w=uDropletCenter.x。
uniform vec4 uP4;
// 槽 22-25：x=uDropletCenter.y（水滴透镜圆心，屏幕物理像素，与 uP4.w 成
// 对）、y=uDropletRadius（<=0 透镜关闭）、z=uDropletDepth（0..1 按压
// 放大深度）、w=uDropletBand（边带厚度，BiliPai LiquidIndicator 10/56·d）。
uniform vec4 uP5;
// 槽 26-29：x=uDropletRefract（边带折射量 14/56·d）、y=uDropletChroma
//（色差强度）、z=uIconOn（1=采样器 1 已绑定 tabRow 捕获图）、
// w=uIconOrigin.x。
uniform vec4 uP6;
// 槽 30-33：x=uIconOrigin.y、yz=uIconSize（栏内容纹理尺寸，物理像素）、
// w=uDropletGapBand（色散外溢带，水滴超出栏缘的溢出量，0=无色散）。
uniform vec4 uP7;
// 槽 34-37：x=uDropletHalfW（胶囊横向半长，<=纵向半径退化圆）、
// y=uDropletTintInvert（tint 动态反色开关）、z=uDropletBarTop（栏顶全局
// y，物理 px）、w=uPageOn（1=采样器 2 已绑定页面捕获图）。
uniform vec4 uP8;
// 槽 38-41：xy=uPageOrigin（页面纹理左上角）、zw=uPageSize（页面纹理
// 尺寸，物理像素）。
uniform vec4 uP9;
// 槽 42：栏底全局 y（物理 px）：与 uDropletBarTop 成对——独立透镜的
//「完整区域画面」归属判据（barC 落在栏上下缘之间=栏面，缘外=缩栏露出
// 的上下原始内容）
uniform float uDropletBarBottom;
// 槽 43-46：rgb=图标 accent（直线色，非预乘）、a 保留。透镜拥有高亮
//（BiliPai "moving capture owns the accent" 同构）：基础行全灰，罩进
// 水滴的图标/文字像素统一重着色为 accent。仅 uIconOn>0.5（水滴实例）
// 时被读取，其余实例不设置（默认 0，compositeIcon 不运行）
uniform vec4 uP10;
// 槽 47-50：x=uSnapOn（1=转场静默窗口：uImage 改读采样器 3 的整屏合成
// 快照——转场期 backdrop 实时采样在部分 Impeller 设备上失效，BiliPai
// 同构的「快照替代实时采样」；0=常规路径）。yz=快照源左上角（屏幕物理
// 像素，全屏快照为 0；chrome 缓存帧为 chrome 面并集、锚定并集左上角，
// 顶层水滴透镜采样时须减去）。w 保留。
uniform vec4 uP11;
// 槽 51-54：xy=快照源宽高（屏幕物理像素；≤0 时回退 uSize=全屏口径，
// 与既有全屏快照消费者行为完全一致）。zw 保留。
uniform vec4 uP12;

// 各槽位语义详注（原 33 散装声明版，解包见 main() 开头）：
//   槽 2  uScrollOffset   槽位保留（滚动耦合波浪默认关闭）
//   槽 3  uRefract        折射强度（物理像素，Dart 已乘 dpr）
//   槽 4  uChroma         色差强度（shell 无色差恒 0）
//   槽 5  uBlurSigma      槽位保留（主体模糊由 compose outer 承担）
//   槽 10 uSpecular       槽位保留（BiliPai 无 rim 高光）
//   槽 16 uEdgeAmount     边带厚度（BiliPai refractionHeight 24px）
//   槽 17 uSaturation     饱和度增益（BiliPai 中档 1.5）
//   槽 18 uDepthEffect    径向深度效应（水滴专用）：①掺径向进边带 SDF
//                         梯度让中心内容参与「鼓起」折射；②>0 启用全
//                         表面凸透镜放大（B 站水滴放大镜观感来源）
//   槽 19 uTime           持续涟漪占位（Impeller 剔除未引用 uniform
//                         会导致槽位错位）
//   槽 20 uSquircleN      squircle 指数（胶囊 2.0 / 非胶囊 2.2）
//   槽 21-22 uDropletCenter 水滴透镜圆心（屏幕物理像素）
//   槽 23 uDropletRadius  透镜半径（<=0 透镜关闭）
//   槽 24 uDropletDepth   按压放大深度（0..1）
//   槽 25 uDropletBand    边带厚度（LiquidIndicator 10/56·d）
//   槽 26 uDropletRefract 边带折射量（14/56·d）
//   槽 27 uDropletChroma  水滴色差强度
//   槽 28 uIconOn         栏内容纹理开关
//   槽 33 uDropletGapBand 色散外溢带（彩虹只画上下缘外溢月牙带）
//   槽 34 uDropletHalfW   胶囊横向半长（<=纵向半径退化圆）
//   槽 35 uDropletTintInvert tint 动态反色开关（亮背景黑 10%/暗背景白 10%）
//   槽 36 uDropletBarTop  栏顶全局 y（物理 px）
//   槽 37 uPageOn         页面纹理开关

// 引擎绑定的实时背景（采样器 0）。
uniform sampler2D uImage;
// 栏内容捕获图（采样器 1，Dart 侧 setImageSampler(1) 绑定）：tabRow
//（图标+文字）的 RepaintBoundary toImage 产物。BiliPai combinedBackdrop
//（materialBackdrop + tabsBackdrop）的 Flutter 等价物——嵌套 backdrop
// 采不到栏面玻璃与图标，透镜要折射「整个底部栏」必须显式喂纹理。
uniform sampler2D uIconTex;
// app 内容捕获图（采样器 2，Dart 侧 setImageSampler(2) 绑定）：页面层
// RepaintBoundary 的 toImageSync 产物（背景色+页面原始内容，不含任何
// 玻璃模糊/栏面 chrome）。BiliPai materialBackdrop 等价物——按压透镜
// 直接折射原始页面内容，不再折射毛玻璃合成结果
uniform sampler2D uPageTex;
// 转场静默窗口的整屏合成快照（采样器 3，Dart 侧 setImageSampler(3) 绑定，
// chrome_glass_frame 静默沿同步抓取）：uSnapOn=1 时 tapRGB 全部改采此
// 纹理——合成期零 backdrop 依赖（BiliPai 转场快照模糊同构），液态折射
// 照常输出、内容定格在切页前
uniform sampler2D uSnapTex;

out vec4 fragColor;

// ── 打包 uniform 的解包目标（文件级全局变量，供下方辅助函数引用）──────
// 命名沿用原散装 uniform（原 uniform 已打包为 uP0-uP9，见上）；GLSL ES
// 全局初始化器必须是常量表达式，故在 main() 开头统一赋值（所有调用点
// 均在赋值之后），函数体零改动。
float uScrollOffset; float uRefract;      float uChroma;       float uBlurSigma;
float uSpecular;     float uRadius;       vec2  uGlassOrigin;
vec2  uGlassSize;    float uEdgeAmount;   float uSaturation;
float uDepthEffect;  float uTime;         float uSquircleN;    vec2  uDropletCenter;
float uDropletRadius;     float uDropletDepth;   float uDropletBand;
float uDropletRefract;    float uDropletChroma;  float uIconOn;
vec2  uIconOrigin;        vec2  uIconSize;       float uDropletGapBand;
float uDropletHalfW;      float uDropletTintInvert;
float uDropletBarTop;     float uPageOn;
vec2  uPageOrigin;        vec2  uPageSize;
vec3  uIconAccent;
float uSnapOn;
vec2  uSnapOrigin;
vec2  uSnapExtent;
float gCenterLuma;

vec2 texel() {
  return 1.0 / max(uSize, vec2(1.0));
}

vec3 tapRGB(vec2 screenPos) {
  // 快照模式：uv =（屏幕坐标 − 快照源左上角）/ 快照源宽高。全屏快照
  // （转场静默沿，origin=0、extent=uSize）与实时 backdrop 口径完全
  // 一致；chrome 缓存帧（顶层水滴透镜）为 chrome 面并集、锚定并集
  // 左上角，须减原点并按并集宽高归一——仅数据源从「合成期实时采样」
  // 换成「定格纹理」，其余不变
  if (uSnapOn > 0.5) {
    vec2 suv = (screenPos - uSnapOrigin) / max(uSnapExtent, vec2(1.0));
    return texture(uSnapTex, clamp(suv, 0.0, 1.0)).rgb;
  }
  return texture(uImage, clamp(screenPos * texel(), 0.0, 1.0)).rgb;
}

// 玻璃面采样：blur 后的 backdrop → 饱和度增益 → 混半透明底色。
// 水滴透镜折射的就是这个面（BiliPai lens() 采样 dock 玻璃面同构）——
// 弯进圆内的是含模糊与白雾的栏面，不是原始页面内容。
vec3 glassFace(vec2 uv) {
  vec2 mn = vec2(0.0);
  vec2 mx = max(uSize - vec2(1.0), vec2(1.0));
  vec3 s = tapRGB(clamp(uv, mn, mx));
  float luma = dot(s, vec3(0.2126, 0.7152, 0.0722));
  s = mix(vec3(luma), s, uSaturation);
  if (uDropletTintInvert > 0.5) {
    // 动态反色 tint：取水滴圆心处（模糊后）折射内容亮度决定黑白。
    // 区域级单点取样——整颗水滴统一黑白，避免逐像素反色在黑白交界的
    // 内容上碎成花斑；smoothstep 窄带过渡防滚动经过明暗阈值时 tint 跳变。
    // 黑 10%/白 10% 与 BiliPai Shadow/Highlight 空闲水滴面完全一致。
    // 按压淡出（BiliPai drawHomeIndicatorSurface 同构）：tint alpha 随
    // 按压进度（dropletDepth，树内按压路径为 depthEffect）线性退场，
    // 全按压只剩 3% 黑——透镜变近全透明，depthEffect 放大 + 边带色散
    // 直接折射出内容彩色光（「按住放大的彩色水滴」），不再被反色罩盖住
    float pressed = clamp(max(uDropletDepth, uDepthEffect), 0.0, 1.0);
    // 圆心亮度在主函数水滴分支每像素只采 1 次（色散 7 连调共享同值）
    float cl = gCenterLuma;
    vec3 tint = mix(vec3(1.0), vec3(0.0), smoothstep(0.45, 0.55, cl));
    float ta = 0.10 * (1.0 - pressed);
    return s * (1.0 - ta - 0.03 * pressed) + tint * ta;
  }
  return s * (1.0 - uBackgroundColor.a) + uBackgroundColor.rgb;
}

// 水滴透镜的玻璃面采样（blur 后的 backdrop，不含图标）。图标由
// compositeIcon 单独锐利合成——图标若随折射坐标一起弯折/色散偏移，
// 会读成「图标被折歪」，故前景与折射面分离（BiliPai 前景不被透镜
// 弯曲同构）。
// toImage 产物为预乘 alpha：out = bg*(1-a) + premul.rgb。
vec3 compositeIcon(vec3 face, vec2 uv) {
  if (uIconOn > 0.5) {
    vec2 icUv = (uv - uIconOrigin) / max(uIconSize, vec2(1.0));
    // 矩形外不采样：clamp 到边缘会把捕获纹理边缘色（上缘红徽标、
    // 下缘红文字）拉成水滴上下缘的红色月牙弧
    if (icUv.x >= 0.0 && icUv.x <= 1.0 && icUv.y >= 0.0 && icUv.y <= 1.0) {
      vec4 ic = texture(uIconTex, icUv);
      // 透镜拥有高亮（BiliPai "In glass mode the moving capture owns
      // the accent" 同构）：罩进水滴的图标/文字像素统一重着色为
      // accent（基础行全灰）。水滴扫过时像素级边界——罩住的部分即时
      // 上色、露出的部分即时去色（用户定稿「露出来的部分就去掉色」）
      face = face * (1.0 - ic.a) + uIconAccent * ic.a;
    }
  }
  return face;
}

// 页面原始内容采样（toImageSync 产物为预乘 alpha；捕获层含背景色填充，
// 边界内 alpha=1）。矩形外返回透明黑——水滴永不越出页面矩形，纯兜底
vec3 tapPage(vec2 screenPos) {
  vec2 uv = (screenPos - uPageOrigin) / max(uPageSize, vec2(1.0));
  if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
    // 采样越出页面捕获矩形：回落实时 backdrop（tapRGB 内 clamp 到屏幕）。
    // 旧「返回纯黑」假设是整页纹理时代「水滴恒不越出页面矩形」；
    // 12-04 页面纹理区域化后，按压放大+边带折射采样可越出小矩形，
    // 纯黑即透镜上下缘黑斑根因（12-05 真机定位）。
    return tapRGB(screenPos);
  }
  return texture(uPageTex, uv).rgb;
}

// 水滴透镜单点采样（BiliPai combinedBackdrop 同构）。按压与静息同一
// 玻璃面：BiliPai 现行 LiquidIndicator（2026-11 上游源码）按压只渐入
// 折射场+高光表面，模糊恒定、无霜化、无中心放大——透明+高光由 surface
// 绘制承担（2026-11-26 用户定稿「想要 bilipai 这种透明加高光的按压
// 放大水滴」；旧「栏带内全强度采 uImage 真实栏面+9 点霜化」作废）。
// 「底栏被弯折」由边带折射场完成（采样向外弯折，见水滴分支 pc 注释）。
// 注意：图标不在此合成——色散会对本函数连调 7 次（7 个色散偏移坐
// 标），带内合成会让图标被叠 7 次 = 七彩鬼影；图标由调用方在色散混
// 合完成后一次性合成（1:1 原位，永不随透镜弯折）
// 透镜内栏带↔页面内容的羽化半宽（物理像素）：旧 ±1.5 太窄，白带与页面
// 内容的交界读成生硬接缝。2026-11-27 用户定稿「透镜下的条小一点，衔接
// 自然点」——配合 Dart 侧栏缘内缩 4 逻辑像素（shell_sliding_nav
// kLensBarBandInset，只喂 lensTap 判定），白带收窄成中央细带、羽化放宽
// 到 ±6 使过渡呈柔和渐变；仅透镜内采样生效，透镜外不经过本函数
const float lensBandFeather = 6.0;

vec3 lensTap(vec2 pageC) {
  vec3 face = glassFace(pageC);
  // band：栏带内=1（读玻璃栏面）、带外=0（读缩栏露出的页面原始内容）
  // ——uDropletBarTop/Bottom「完整区域画面」归属判据。旧实现
  // `1.0 - band * min(uPageOn, 0.0)` 因 min(x,0.0)≤0（uPageOn 恒为
  // 0/1）权重恒 1、结果恒等 face，页面内容从未掺入——透镜里的白带
  // 即 backdrop 整条硬边栏面。现真正生效：带内栏面、带外页面原始
  // 内容；uPageOn=0（页面纹理未绑）时权重恒 1 退回 face 兜底，mini
  // 播放条等其余实例行为不变；uPageOn/tapPage 引用保留防 Impeller
  // DCE 槽位错位
  float band =
      smoothstep(uDropletBarTop - lensBandFeather,
                 uDropletBarTop + lensBandFeather, pageC.y) *
      (1.0 -
       smoothstep(uDropletBarBottom - lensBandFeather,
                  uDropletBarBottom + lensBandFeather, pageC.y));
  return mix(tapPage(pageC), face, band * uPageOn + (1.0 - uPageOn));
}

void main() {
  // ── unpack：打包 uniform 解回原散装语义（赋值给文件级全局，函数体零改动）──
  uScrollOffset = uP0.x;        // 槽 2
  uRefract      = uP0.y;        // 槽 3
  uChroma       = uP0.z;        // 槽 4
  uBlurSigma    = uP0.w;        // 槽 5
  uSpecular     = uP2.x;        // 槽 10
  uRadius       = uP2.y;        // 槽 11
  uGlassOrigin  = uP2.zw;       // 槽 12-13
  uGlassSize    = uP3.xy;       // 槽 14-15
  uEdgeAmount   = uP3.z;        // 槽 16
  uSaturation   = uP3.w;        // 槽 17
  uDepthEffect  = uP4.x;        // 槽 18
  uTime         = uP4.y;        // 槽 19
  uSquircleN    = uP4.z;        // 槽 20
  uDropletCenter = vec2(uP4.w, uP5.x); // 槽 21-22
  uDropletRadius     = uP5.y;   // 槽 23
  uDropletDepth      = uP5.z;   // 槽 24
  uDropletBand       = uP5.w;   // 槽 25
  uDropletRefract    = uP6.x;   // 槽 26
  uDropletChroma     = uP6.y;   // 槽 27
  uIconOn            = uP6.z;   // 槽 28
  uIconOrigin        = vec2(uP6.w, uP7.x); // 槽 29-30
  uIconSize          = uP7.yz;  // 槽 31-32
  uDropletGapBand    = uP7.w;   // 槽 33
  uDropletHalfW      = uP8.x;   // 槽 34
  uDropletTintInvert = uP8.y;   // 槽 35
  uDropletBarTop     = uP8.z;   // 槽 36
  uPageOn            = uP8.w;   // 槽 37
  uPageOrigin        = uP9.xy;  // 槽 38-39
  uPageSize          = uP9.zw;  // 槽 40-41
  // uDropletBarBottom 为独立 float uniform（槽 42），无需解包
  uIconAccent        = uP10.rgb; // 槽 43-45（图标 accent 直线色）
  uSnapOn            = uP11.x;   // 槽 47
  uSnapOrigin        = uP11.yz;  // 槽 48-49（快照源左上角，物理 px）
  // 槽 51-52：快照源宽高（物理 px）；未写入（≤0，全屏快照消费者）回退
  // uSize——与旧「全屏快照 uv = screenPos×texel()」逐位等价
  uSnapExtent = (uP12.x > 0.5 && uP12.y > 0.5) ? uP12.xy : uSize;
  gCenterLuma = 0.0;

  vec2 p = FlutterFragCoord().xy;

  // 玻璃局部坐标（中心为原点）——BiliPai 的 p = fragCoord - center 语义。
  vec2 c = p - (uGlassOrigin + uGlassSize * 0.5);

  // 连续曲率（superellipse）SDF：零线与 Dart squircle 裁剪路径精确重合
  //（0.88 只缩放梯度≈带厚，不移动边界）。曾用圆角矩形 SDF——角部弧线
  // 与 squircle 裁剪边错开数像素，深色下折射带在角部读成第二道「方角」
  vec2 half2size = uGlassSize * 0.5;
  vec2 q = abs(c) - max(half2size - vec2(uRadius), vec2(0.0));
  vec2 qq = max(q, vec2(0.0));
  float cornerTerm;
  if (uSquircleN == 2.0) {
    cornerTerm = sqrt(qq.x * qq.x + qq.y * qq.y);
  } else {
    cornerTerm =
        pow(pow(qq.x, uSquircleN) + pow(qq.y, uSquircleN), 1.0 / uSquircleN);
  }
  float corner = cornerTerm - uRadius;
  float sd = corner * 0.88 + min(max(q.x, q.y), 0.0);

  // —— 边缘透镜折射（BiliPai Lens.kt 原版公式逐行对齐）——
  // 剖面 = circleMap(1 - depth/H) = 1 - sqrt(1 - x²)：位移在贴边处最大、
  // 向内沿圆弧快速衰减（半带处仅 ~13%、内界斜率为 0 平滑归零）。这是
  // BiliPai「只有贴边一圈在弯」观感的来源；不能换成 edge² 二次衰减
  //（中带位移偏大，会「还没靠近就开始折射」）。
  vec2 uv = p;

  // —— 全表面凸透镜放大（先做，边带折射在最终屏幕空间全强度作用）——
  // depthEffect>0 的水滴：采样坐标往圆心收，内部整个背景被放大（B 站
  // 水滴「折射整个背景」的观感来源）；玻璃壳 depthEffect=0 不受影响。
  // 系数 0.40：depthEffect=1 时 mix 0.40（缘部采样收到 0.6r，约放大
  // 1.67 倍，「整个圆内都在折射」的透镜感更强）；上限 0.5 防过度畸变
  if (uDepthEffect > 0.0 && sd < 0.0) {
    vec2 centerUV = uGlassOrigin + uGlassSize * 0.5;
    uv = mix(uv, centerUV, min(uDepthEffect * 0.40, 0.5));
  }

  if (sd < 0.0 && uEdgeAmount > 0.0 && uRefract > 0.0) {
    float depth = -sd;
    if (depth < uEdgeAmount) {
      float x = 1.0 - depth / uEdgeAmount;
      float d = (1.0 - sqrt(max(0.0, 1.0 - x * x))) * uRefract;
      if (d > 0.001) {
        // SDF 外向梯度（BiliPai gradSdRoundedRect 原版）：直边区垂直于最近
        // 边、圆角区沿角心径向。不能用 normalize(c / size)——长条胶囊上
        // 方向会斜掉，折射位置/大小对不上、相邻内容被横向串色。
        float gradRadius = min(uRadius * 1.5, min(half2size.x, half2size.y));
        vec2 cornerCoord = abs(c) - max(half2size - vec2(gradRadius), vec2(0.0));
        vec2 direction;
        if (cornerCoord.x >= 0.0 || cornerCoord.y >= 0.0) {
          direction = sign(c) * normalize(max(cornerCoord, vec2(0.0)));
        } else {
          float gradX = step(cornerCoord.y, cornerCoord.x);
          direction = sign(c) * vec2(gradX, 1.0 - gradX);
        }
        // depthEffect（Halcyon Lens.kt：grad = normalize(gradSd +
        // depthEffect·normalize(centeredCoord))）：掺入径向分量，中心内容
        // 也被弯折，水滴「鼓包/放大镜」观感的来源。c 在中心为 0 向量，
        // GLSL normalize(0) 未定义，用长度下限兜底。
        direction = normalize(
          direction + uDepthEffect * (c / max(length(c), 1e-3)));
        // BiliPai 传负 refractionAmount（Lens.kt：-scaledRefractionAmount），
        // 即 refractedCoord = coord − d·grad：向内采样，边缘显示往里更深处
        // 的内容（往里压的透镜观感）；往外采样方向就反了。
        uv -= direction * d;
      }
    }
  }

  // 持续涟漪已移除（BiliPai 透镜是静态的，无时间驱动波）：此前的 uTime
  // 行进波会把按住/拖动时折叠进边带的内容（图标/文字）撕成随时间晃动的
  // 碎片，且与静止冻结抓屏（blit 无动画）互相矛盾。
  // 槽 19 uTime 保留占位（Impeller 剔除未引用 uniform 会导致槽位错位）。
  uv -= vec2(0.0, uTime * 0.0);

  // 采样点只 clamp 到屏幕内：向内折射采样的是玻璃下方的内容，正常不会
  // 越界；clamp 只做屏幕边界兜底。
  // 水滴实例整矩形由下方水滴分支覆写 result：跳过被丢弃的前置壳采样
  vec3 result = vec3(0.0);
  if (uDropletRadius <= 0.5) {
    vec2 minUV = vec2(0.0);
    vec2 maxUV = max(uSize - vec2(1.0), vec2(1.0));
    vec3 sampled = tapRGB(clamp(uv, minUV, maxUV));

    // 亚像素色差微颤（BiliPai shell 恒为 0，保留参数位）。
    if (uChroma > 0.001) {
      float ab = uChroma * 0.35;
      vec2 abDir = vec2(ab * 4.0, ab * 1.5);
      sampled.r = tapRGB(clamp(uv + abDir, minUV, maxUV)).r;
      sampled.b = tapRGB(clamp(uv - abDir, minUV, maxUV)).b;
    }

    // 饱和度增益：透过玻璃的色彩更鲜艳水润（BiliPai 中档 1.5，Haze 材质等效）。
    float luma = dot(sampled, vec3(0.2126, 0.7152, 0.0722));
    sampled = mix(vec3(luma), sampled, uSaturation);

    // 与半透明底色混合保证可读性（BiliPai 同款：sampled*(1-a) + bg）。
    result = sampled * (1.0 - uBackgroundColor.a) + uBackgroundColor.rgb;
  }

  // —— 水滴透镜（BiliPai LiquidLens ROUNDED_RECT_REFRACTION_
  // WITH_DISPERSION 严格同构，底栏玻璃专用）——折射只作用于贴边
  // band 宽的边缘带：内部 -sd >= band 区域 1:1 原样采样，零放大
  // （BiliPai 无全表面放大，depthEffect 只拧位移方向）。位移方向 =
  // 外法向 + depthEffect×径向，采样坐标 + d·grad 向外偏——边缘带把
  // 水滴外的底栏/页面内容吸进来压缩显示（「底栏被水滴缩小」的来源）。
  // 区域外像素完全不变
  if (uDropletRadius > 0.5) {
    vec2 dc = p - uDropletCenter;
    // 胶囊 SDF（BiliPai 指示器 stadium 同构）：横向半长
    // max(uDropletHalfW, r)、纵向半径 r，两端相切圆心距 halfW-r；
    // halfW <= r 退化为圆（sd = length(dc) - r）
    float halfW = max(uDropletHalfW, uDropletRadius);
    float coreX = max(abs(dc.x) - (halfW - uDropletRadius), 0.0);
    float coreLen = max(length(vec2(coreX, dc.y)), 1e-3);
    float sd = coreLen - uDropletRadius;
    // 按压进度（BiliPai progress）：水滴/外投影两分支共用，声明在外层
    float pressedSh = clamp(max(uDropletDepth, uDepthEffect), 0.0, 1.0);
    // 整矩形走透镜分支：rect 与 SDF 几何失配的兜底条带（按压 swell 期间
    // rect 与 lensR 不同步的边缘区）旧结构回落壳层玻璃路径——backdrop
    // 含真实栏面图标文字，与放大捕获图标叠成双影（用户截图否决）。失配
    // 区 fromEdge=0 零折射，但仍走透镜面采样保持观感一致
    float fromEdge = max(-sd, 0.0);
    // 折射剖面半径：静息=贴边带（原 band 行为不变）；按压收缩到 35%
    // 半径的镜缘环带，外推只作用于镜缘环带、镜心保持 1:1 原样（BiliPai
    // 现行源码 depthEffect 只拧位移方向、无全表面放大——「图标不会有
    // 变化」2026-11-26 用户定稿）
    float profR = mix(uDropletBand, uDropletRadius * 0.35, pressedSh);
    float dsh = 0.0;
    vec2 grad = vec2(0.0);
    if (sd < 0.0 && uDropletRefract > 0.0 && profR > 0.0 &&
        fromEdge < profR) {
        float x = 1.0 - fromEdge / profR;
        dsh = (1.0 - sqrt(max(0.0, 1.0 - x * x))) * uDropletRefract;
        if (dsh > 0.001) {
          // 位移方向（BiliPai grad = normalize(gradSd + depthEffect·
          // normalize(dc)) 同构）：胶囊 SDF 外向梯度（圆端沿端心径向、
          // 直边区垂直于边）+ 按压时往径向拧
          vec2 eg = (coreX > 0.0)
              ? vec2(sign(dc.x) * coreX, dc.y) / coreLen
              : vec2(0.0, sign(dc.y));
          grad = normalize(eg + uDropletDepth * normalize(dc));
        }
      }
      // 镜心 1:1（dsh(镜心)=0）+ 镜缘压缩：径向场 pc = p - dsh·grad
      //（grad 外向）采样向镜心收——BiliPai circleMap 原版观感。静息与
      // 按压同一方向同一公式，区别只在 profR（band→0.35R）
      // 光谱色散（BiliPai dispersedCoord = d·grad·intensity 同构）：
      // 偏移幅度正比折射位移 d、方向全径向。
      // 掩膜（BiliPai 实机按压截图定稿 2026-11）：彩虹缘布满透镜边缘
      // 一圈——贴边最强、向内 35% 半径衰减；外溢月牙带（gapBand）或
      // 按压态任一使能——透镜收进栏内后按压不再外溢（gapBand=0），
      // 按压需独立渐入色散（BiliPai aberrationStrength 随 motion
      // fraction 渐入同构）
      float dispW = (1.0 - smoothstep(0.0, uDropletRadius * 0.35, -sd)) *
          max(smoothstep(0.0, 8.0, uDropletGapBand),
              smoothstep(0.0, 0.3, pressedSh));
      vec3 droplet;
      // 圆心亮度固定取 uDropletCenter：tintInvert 时每像素只采 1 次（旧实现
      // 在 lensTap 内随 7 谱色散重复采同一坐标 7 次），颜色数值完全一致
      if (uDropletTintInvert > 0.5) {
        vec2 cmx = max(uSize - vec2(1.0), vec2(1.0));
        vec3 cs = tapRGB(clamp(uDropletCenter, vec2(0.0), cmx));
        gCenterLuma = dot(cs, vec3(0.2126, 0.7152, 0.0722));
      }
      // 按压径向场（BiliPai 现行 LiquidIndicator 源码对齐 2026-11-26）——
      // 单一边带外推场（refractionHeight/Amount 随 motion 渐强）：
      // ① 镜心 1:1：无全表面放大（上游 depthEffect 只拧位移方向，不缩
      //    放大采样；「图标不会有变化」用户定稿）
      // ② 边带压缩：dsh·grad 向镜心收采样，镜缘内容被向外推开压缩成
      //    一圈（「折弯底部栏」——栏缘绕透镜向外绕行）
      // 方向：静息与按压一致（采样向镜心收 = 镜缘内容被向外推开）——
      // BiliPai 折弯底部栏同构：栏缘绕透镜向外绕行。旧按压翻转为向外
      // 采样（内容吸入镜内）与上游相反（2026-11-26 用户定稿「里面的
      // 效果反了」），已撤销
      vec2 pc = p - dsh * grad;
      // 注意：镜心区域（fromEdge >= profR）dsh=0 → pc=p 严格 1:1——
      // BiliPai 同构（上游 -sd >= refractionHeight 直接原样采样）。此前
      // 尝试过全镜面微缩（pc += dc·0.09·pressedSh），把镜心周围内容也
      // 缩了——用户对照 BiliPai「中间正常的，只是边缘有折射」否决，已撤
      if (dsh > 0.001 && uDropletChroma > 0.001 && dispW > 0.0) {
        // 色散全径向（BiliPai dispersedCoord = d·grad·intensity 原版）：
        // 只取 grad.x 时水滴顶部 grad.x≈0，鼓出月牙永远无彩虹（用户
        // 截图否决「外面的部分要加彩色」）。改径向后栏内白面均匀无
        // 色散可读、图标在色散之后合成不参与偏移——彩虹集中在有内容
        // 梯度的月牙带（BiliPai dock 指示器上下缘 chromaticEdgeBand
        // 同构）
        // 色散偏移跟随折射位移场（p - pc = 当前位移矢量 = 径向 dsh·grad）
        vec2 off = (p - pc) * (uDropletChroma * dispW);
        vec3 red = lensTap(pc + off);
        vec3 orange = lensTap(pc + off * (2.0 / 3.0));
        vec3 yellow = lensTap(pc + off * (1.0 / 3.0));
        vec3 green = lensTap(pc);
        vec3 cyan = lensTap(pc - off * (1.0 / 3.0));
        vec3 blue = lensTap(pc - off * (2.0 / 3.0));
        vec3 purple = lensTap(pc - off);
        droplet = vec3(
          (red.r + orange.r + yellow.r) / 3.5 + purple.r / 7.0,
          orange.g / 7.0 + (yellow.g + green.g + cyan.g) / 3.5,
          (cyan.b + blue.b + purple.b) / 3.0
        );
      } else {
        droplet = lensTap(pc);
      }
      // 透镜采样结果落盘：按压同样必须用 droplet——此前仅在静息分支
      // 赋值，按压态 droplet 算完全程丢弃，result 保留壳层路径值（无
      // 折射原始 backdrop + sat 增益 + tint）= 按压「纯透镜带一层模糊、
      // 无任何弯折」的直接根因（真机截图确认：弯折场从未输出）
      result = droplet;
      // 图标合成（一次性，色散混合完成后）：恒 1:1 原位合成捕获图标
      // ——BiliPai 现行同构（tabRow 图标画在透镜之上，永不随透镜弯折/
      // 放大；「他图标不会有变化」用户定稿）。孔恒开（Dart 侧实图标
      // 全程让位），玻璃面折射的是无图标栏面
      result = compositeIcon(result, p);
      // 边缘高光（BiliPai 实机按压同构：顶缘亮带 ~8px 且明显）：贴边
      // 6px 亮环，玻璃胶囊厚度感。仅按压态生效——静息多出一圈亮环被
      // 读成第二个圆（用户截图否决「现在这是什么东西」），静息样式
      // 保持无 rim 的已确认观感
      float rimW = 1.0 - smoothstep(0.0, 6.0, fromEdge);
      result = mix(result, vec3(1.0),
          rimW * 0.55 * smoothstep(0.0, 0.3, pressedSh));
  } // uDropletRadius > 0.5（水滴实例：整矩形透镜分支）

  // 槽位保留：Impeller 会剔除未引用的 uniform，导致后续槽位整体错位；
  // 显式乘 0 占位（uScrollOffset/uBlurSigma/uSpecular 本配方不参与渲染）。
  result += vec3((uScrollOffset + uBlurSigma + uSpecular) * 0.0);

  // 抖动（dither）：每物理像素 ±1/255 随机偏移，打破 8-bit 量化的色阶断层。
  // 静态噪声，肉眼只会觉得渐变更顺滑。
  result += (fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453) - 0.5) * (2.0 / 255.0);

  fragColor = vec4(result, 1.0);
}

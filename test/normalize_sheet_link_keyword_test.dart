import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_music_mobile/src/plugin/plugin_catalog.dart';

// 背景：BakaMusic QQ[T] 插件 URL 正则有缺陷（playlist.html?id=... 解析不出
// 歌单 ID，只有 &id= 才命中），应用侧须先把链接规范化成纯 ID 再传插件。
// 实现改为优先调 Rust（Core music/playlist_link 单点实现），失败回退 Dart
// 实现；Rust 不可用（测试环境未加载 native 库）时走 Dart fallback，行为一致。
void main() {
  test('QQ n3 页面链接（?id= 开头）规范化为纯 ID', () async {
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'https://i2.y.qq.com/n3/other/pages/details/playlist.html?id=2301168231&hosteuin=',
      ),
      '2301168231',
    );
  });

  test('QQ taoge 分享链接', () async {
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'https://i.y.qq.com/n2/m/share/details/taoge.html?hosteuin=xxx&id=8722212590',
      ),
      '8722212590',
    );
  });

  test('网易/酷我/酷狗链接', () async {
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'https://music.163.com/playlist?id=7268074324&userid=1',
      ),
      '7268074324',
    );
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'https://www.kuwo.cn/playlist_detail/123456',
      ),
      '123456',
    );
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'https://www.kugou.com/playlist/99.html',
      ),
      '99',
    );
  });

  test('纯数字 ID 与非链接输入原样返回', () async {
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword('2301168231'),
      '2301168231',
    );
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword('周杰伦精选'),
      '周杰伦精选',
    );
  });

  test('无法识别的链接原样返回（交由插件自行处理）', () async {
    expect(
      await PluginCatalogService.normalizeSheetLinkKeyword(
        'https://example.com/x',
      ),
      'https://example.com/x',
    );
  });

  // 反馈实测：QQ 客户端分享的 n3 链接无 id 参数（hosteuin 只是分享者
  // uin，换不出 disstid），须标记「缺 id」让导入链路跳过插件直传，
  // 避免插件把链接当搜索词导入到无关歌单。
  test('QQ 无 id 分享页链接标记为缺歌单 ID', () {
    const feedbackLink =
        'https://i2.y.qq.com/n3/other/pages/details/playlist.html?platform=118&appshare=android_qq&appversion=20090508&hosteuin=oK6kowEAoK4z7eS5NK4F7i-';
    expect(PluginCatalogService.qqShareLinkMissingId(feedbackLink), isTrue);
    expect(
      PluginCatalogService.qqShareLinkMissingId('分享歌单 $feedbackLink 快听'),
      isTrue,
    );
    expect(
      PluginCatalogService.qqShareLinkMissingId(
        'https://i.y.qq.com/n2/m/share/details/taoge.html?hosteuin=abc',
      ),
      isTrue,
    );
  });

  test('带 id 的 QQ 链接与其它平台链接不算缺 ID', () {
    expect(
      PluginCatalogService.qqShareLinkMissingId(
        'https://i2.y.qq.com/n3/other/pages/details/playlist.html?id=2301168231&hosteuin=',
      ),
      isFalse,
    );
    expect(
      PluginCatalogService.qqShareLinkMissingId(
        'https://i.y.qq.com/n2/m/share/details/taoge.html?hosteuin=abc&id=8722212590',
      ),
      isFalse,
    );
    expect(
      PluginCatalogService.qqShareLinkMissingId(
        'https://music.163.com/playlist?id=7268074324',
      ),
      isFalse,
    );
  });
}

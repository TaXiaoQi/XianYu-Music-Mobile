import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xianyu_music_mobile/src/cloud/share_link_parser.dart';
import 'package:xianyu_music_mobile/src/rust/frb_generated.dart' show RustLib;

// Core cloud/parser parse_share_url 接入抽查：优先 Rust（DLL 存在时），
// 各盘 provider id / shareId / 提取码形态与 Dart fallback 一致。
void main() {
  final dllPath =
      Platform.environment['XIANYU_DLL'] ??
      p.join('rust', 'target', 'debug', 'xianyu_core.dll');
  final hasDll = File(dllPath).existsSync();

  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (!hasDll) return;
    await RustLib.init(externalLibrary: ExternalLibrary.open(dllPath));
  });

  test('百度：?pwd= 提取码', () async {
    final i = await parseUrlToProvider(
      'https://pan.baidu.com/s/1AbC_d-9?pwd=xy12',
    );
    expect(i, isNotNull);
    expect(i!.providerId, 'baidu');
    expect(i.shareId, 'AbC_d-9');
    expect(i.passcode, 'xy12');
  });

  test('百度短链：#/s/1xxx', () async {
    final i = await parseUrlToProvider(
      'https://pan.baidu.com/share/init?surl=AbC_d-9',
    );
    expect(i!.providerId, 'baidu');
    expect(i.shareId, 'AbC_d-9');
  });

  test('阿里：alipan/aliyundrive', () async {
    final i = await parseUrlToProvider('https://www.alipan.com/s/abcDEF123');
    expect(i!.providerId, 'aliyun');
    expect(i.shareId, 'abcDEF123');
    final j = await parseUrlToProvider(
      'https://www.aliyundrive.com/s/abcDEF123?pwd=99',
    );
    expect(j!.providerId, 'aliyun');
    expect(j.passcode, '99');
  });

  test('夸克：#提取码 优先于 ?pwd=', () async {
    final i = await parseUrlToProvider('https://pan.quark.cn/s/8a1b#提取码:xy');
    expect(i!.providerId, 'quark');
    expect(i.shareId, '8a1b');
    expect(i.passcode, isNotNull);
  });

  test('UC：drive.uc.cn/s/xxx', () async {
    final i = await parseUrlToProvider('https://drive.uc.cn/s/8a1b2c');
    expect(i!.providerId, 'uc');
    expect(i.shareId, '8a1b2c');
  });

  test('天翼：/t/ 与 web/share?code=', () async {
    final i = await parseUrlToProvider(
      'https://cloud.189.cn/t/AbCdEf0?accessCode=5678',
    );
    expect(i!.providerId, 'ecloud189');
    expect(i.shareId, 'AbCdEf0');
    expect(i.passcode, '5678');
    final j = await parseUrlToProvider(
      'https://cloud.189.cn/web/share?code=z9y8',
    );
    expect(j!.providerId, 'ecloud189');
    expect(j.shareId, 'z9y8');
  });

  test('139：shareweb/#/w/i/xxx', () async {
    final i = await parseUrlToProvider(
      'https://yun.139.com/shareweb/#/w/i/abcDEF123',
    );
    expect(i!.providerId, 'mobile139');
    expect(i.shareId, 'abcDEF123');
  });

  test('迅雷：#提取码', () async {
    final i = await parseUrlToProvider('https://pan.xunlei.com/s/abcXY#pwd');
    expect(i!.providerId, 'thunder');
    expect(i.shareId, 'abcXY');
    expect(i.passcode, 'pwd');
  });

  test('123 盘：新域名连字符 key 与经典域名', () async {
    final i = await parseUrlToProvider(
      'https://vip.share.123pan.cn/123pan/aaa-bbb-ccc',
    );
    expect(i!.providerId, 'pan123');
    expect(i.shareId, 'aaa-bbb-ccc');
    final j = await parseUrlToProvider(
      'https://www.123pan.com/s/abcDEF?pwd=xy',
    );
    expect(j!.providerId, 'pan123');
    expect(j.shareId, 'abcDEF');
    expect(j.passcode, 'xy');
  });

  test('PikPak / 蓝奏 / 微云', () async {
    final pik = await parseUrlToProvider('https://mypikpak.com/s/abc123');
    expect(pik!.providerId, 'pikpak');
    expect(pik.shareId, 'abc123');

    final lan = await parseUrlToProvider('https://www.lanzou.com/s/bc123');
    expect(lan!.providerId, 'lanzou');
    expect(lan.shareId, 'bc123');
    final lann = await parseUrlToProvider('https://lanzn.com/s/bc456');
    expect(lann!.providerId, 'lanzou');
    expect(lann.shareId, 'bc456');

    final wy = await parseUrlToProvider('https://share.weiyun.com/kQwErb123');
    expect(wy!.providerId, 'weiyun');
    expect(wy.shareId, 'kQwErb123');
  });

  test('未识别 / 空串返回 null', () async {
    expect(await parseUrlToProvider('https://example.com/x'), isNull);
    expect(await parseUrlToProvider('   '), isNull);
  });
}

#!/usr/bin/env python3
"""从 test/fixtures/core/settings_section_map.json 生成
lib/src/sync/settings_section_map.generated.dart。

数据流：Core settings_sync.rs → tests/core_fixtures.rs 生成
settings_section_map.json → 移动端拷贝 test/fixtures/core/ → 本脚本。
历史 bug：此前生成器把 Python list 直接 f-string 进 Dart 字面量，
产出 `<String>[['theme']]` 列表套列表导致整 lib 编译失败。本脚本
显式渲染每个字符串字面量，并在生成后自检禁止 `[['` 出现。

用法：python tool/gen_settings_section_map.py   （在仓库根 XianYu-Music-Mobile 下）
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "test" / "fixtures" / "core" / "settings_section_map.json"
OUT = ROOT / "lib" / "src" / "sync" / "settings_section_map.generated.dart"


def dart_list_str(values):
    """渲染 List<String> 字面量：显式逐个引号，绝不嵌 list repr。"""
    return "<String>[" + ", ".join("'%s'" % v for v in values) + "]"


def main():
    fx = json.loads(FIXTURE.read_text(encoding="utf-8"))
    common = fx["common_keys"]
    device_local = fx["device_local_keys"]
    audio_fields = fx["audio_section_fields"]
    mobile_extras = fx["mobile_extras_fields"]
    vectors = {v["key"]: v["sections"] for v in fx["vectors"]}

    lines = [
        "// 自动生成：勿手改。由 tool/gen_settings_section_map.py 从",
        "// test/fixtures/core/settings_section_map.json 生成。数据源自",
        "// XianYu-Music-Core src/settings_sync.rs section_affected（设置键→分节",
        "// 映射 + LWW 账本写入语义单点），fixture 锁见 Core tests/core_fixtures.rs；",
        "// test/settings_section_map_test.dart 校验本文件与 fixture 一致。",
        "",
        "/// 公共层 canonical 键 v1（对齐 kCommonSettingKeys，Core 单点为准）",
        "const List<String> kCoreCommonSettingKeys = %s;" % dart_list_str(common),
        "",
        "/// 设备本地键（桌面 + Mobile 原表并集，不参与同步、不戳任何账本）",
        "const List<String> kCoreDeviceLocalKeys = %s;" % dart_list_str(device_local),
        "",
        "/// Mobile audio 分节聚合字段",
        "const List<String> kCoreAudioSectionFields = %s;" % dart_list_str(audio_fields),
        "",
        "/// Mobile mobileExtras 分节聚合字段",
        "const List<String> kCoreMobileExtrasFields = %s;" % dart_list_str(mobile_extras),
        "",
        "/// 全键映射向量（key → 受影响分节；设备本地键 → []）",
        "const Map<String, List<String>> kCoreSectionAffected = <String, List<String>>{",
    ]
    for key, sections in vectors.items():
        lines.append("  '%s': %s," % (key, dart_list_str(sections)))
    lines += [
        "};",
        "",
        "/// 设置键 → 受影响分节（未知键回落 identity，对齐桌面语义）",
        "List<String> coreSectionAffected(String key) {",
        "  if (kCoreDeviceLocalKeys.contains(key)) return const <String>[];",
        "  final hit = kCoreSectionAffected[key];",
        "  return hit ?? <String>[key];",
        "}",
    ]
    text = "\n".join(lines) + "\n"

    # ---- 自检：历史 bug 回归断言 ----
    assert "[['" not in text, "自检失败：输出仍含列表套列表 [['"
    assert not re.search(r"<String>\s*\[\s*\[", text), "自检失败：嵌套 list 字面量"
    for key, sections in vectors.items():
        expect = "  '%s': %s," % (key, dart_list_str(sections))
        assert expect in text, "自检失败：键 %s 未按预期渲染" % key

    OUT.write_text(text, encoding="utf-8")
    print("OK: %s（%d 键，%d 向量）" % (OUT, len(common) + len(device_local) + len(audio_fields) + len(mobile_extras), len(vectors)), file=sys.stderr)


if __name__ == "__main__":
    main()

import 'settings.dart';
import 'settings_sync_codec1.dart';
import 'settings_sync_codec2.dart';
import 'settings_sync_codec_base.dart';

/// mobileExtras 分节字段编解码表（枚举按 .name 序列化）。
final List<ExtraField> mobileExtrasCodec = [
  ...mobileExtrasCodecPart1,
  ...mobileExtrasCodecPart2,
  ...mobileExtrasCodecPart3,
];

/// mobileExtras 分节落载：枚举按 .name 序列化。
Map<String, dynamic> mobileExtrasToSyncMap(AppSettings s) => {
  for (final f in mobileExtrasCodec) f.key: f.get(s),
};

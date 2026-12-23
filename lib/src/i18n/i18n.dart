import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:xianyu_client_shared/i18n_engine.dart';

import '../rust/api.dart' show s2TConvert;
import 'en_dict_gen.dart';
import 'en_dict_manual.dart';
import 'tw_dict.dart';

export 'package:xianyu_client_shared/i18n_engine.dart'
    show I18nEngine, I18nMode;

final Map<String, String> enDict = {...enDictGen, ...enDictManual};

final I18nEngine _engine = I18nEngine(
  enDict: enDict,
  twDict: twDict,
  coreConvert: s2TConvert,
);

class I18n {
  I18n._();

  static I18nMode get mode => _engine.mode;

  static set mode(I18nMode m) => _engine.setMode(m);

  static final ValueNotifier<int> modeVersion = _engine.modeVersion;

  static void setMode(I18nMode m) => _engine.setMode(m);
}

String tr(String source, [Map<String, Object>? args]) =>
    _engine.tr(source, args);

String localizeLyricText(String text) => _engine.localizeLyricText(text);

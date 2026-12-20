part of 'app.dart';

extension _XianYuAppStatePart3 on _XianYuAppState {
  I18nMode _modeForSystemLocale() {
    final locales = WidgetsBinding.instance.platformDispatcher.locales;
    if (locales.isEmpty) return I18nMode.zhCn;
    final first = locales.first;
    switch (first.languageCode) {
      case 'en':
        return I18nMode.en;
      case 'zh':
        final cc = first.countryCode;
        if (first.scriptCode == 'Hant' ||
            cc == 'TW' ||
            cc == 'HK' ||
            cc == 'MO') {
          return I18nMode.zhTw;
        }
        return I18nMode.zhCn;
    }
    return I18nMode.zhCn;
  }
}

export 'package:xianyu_client_shared/http_login_support.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/http_login_support.dart';

final httpLoginGateProvider = Provider<HttpLoginGate>(
  (ref) => HttpLoginGate(),
);

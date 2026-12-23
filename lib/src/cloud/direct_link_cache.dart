export 'package:xianyu_client_shared/direct_link_cache.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:xianyu_client_shared/direct_link_cache.dart';

final directLinkCacheProvider = Provider<DirectLinkCache>(
  (ref) => DirectLinkCache(),
);

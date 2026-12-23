import 'package:xianyu_client_shared/plugin_models.dart';
import 'package:xianyu_client_shared/plugin_user_vars.dart';

import 'plugin_engine.dart';

export 'package:xianyu_client_shared/plugin_user_vars.dart';

Future<List<PluginUserVar>> getPluginUserVars(
  PluginEngine engine,
  PluginSource source,
) => resolvePluginUserVars(
  usesMfSandbox: source.format.usesMfSandbox,
  ensureLoaded: () => engine.ensureLoaded(source),
);

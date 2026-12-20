import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../rust/api.dart' as frb;

/// 音频工具页的 Rust 能力封装。页面只依赖本服务，不直接依赖 FRB 生成层，
/// 便于统一错误处理、参数约束和测试替身。
class ToolboxService {
  const ToolboxService();

  String sanitizeFilename(String name) => frb.sanitizeFilename(name: name);

  Future<String> decryptQmcFileStandalone({
    required String filePath,
    String? ekey,
  }) => frb.decryptQmcFileStandalone(filePath: filePath, ekey: ekey);

  Future<double> audioProbeDuration({required String path}) =>
      frb.audioProbeDuration(path: path);

  Future<String> trimAudio({
    required String inputPath,
    required String outDir,
    required String optionsJson,
  }) => frb.trimAudio(
    inputPath: inputPath,
    outDir: outDir,
    optionsJson: optionsJson,
  );

  Future<String> convertAudioBatch({
    required List<String> inputPaths,
    required String outDir,
    required String optionsJson,
  }) => frb.convertAudioBatch(
    inputPaths: inputPaths,
    outDir: outDir,
    optionsJson: optionsJson,
  );
}

final toolboxServiceProvider = Provider<ToolboxService>(
  (ref) => const ToolboxService(),
);

import 'dart:convert';
import 'dart:io';

/// A generated model saved on the proxy machine, so it can be shown again
/// instantly (Meshy's own download links expire).
class SavedModel {
  const SavedModel({
    required this.id,
    required this.prompt,
    required this.fileName,
    required this.createdAt,
    this.facts = const <String>[],
    this.factsSource,
    this.thumbnailUrl,
    this.hidden = false,
  });

  final String id;
  final String prompt;
  final String fileName;
  final DateTime createdAt;
  final List<String> facts;
  final String? factsSource;
  final String? thumbnailUrl;

  /// Left out of the app's library list. Typing its name still shows it.
  final bool hidden;

  /// Path the phone requests on the proxy to download the GLB.
  String get glbPath => '/models/$fileName';

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'prompt': prompt,
    'fileName': fileName,
    'glbPath': glbPath,
    'createdAt': createdAt.toIso8601String(),
    'facts': facts,
    'factsSource': factsSource,
    'thumbnailUrl': thumbnailUrl,
    if (hidden) 'hidden': true,
  };

  static SavedModel? tryFromJson(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    final prompt = json['prompt'];
    final fileName = json['fileName'];
    if (id is! String || prompt is! String || fileName is! String) return null;
    final facts = json['facts'];
    return SavedModel(
      id: id,
      prompt: prompt,
      fileName: fileName,
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now().toUtc(),
      facts: facts is List ? facts.whereType<String>().toList() : <String>[],
      factsSource: json['factsSource'] as String?,
      thumbnailUrl: json['thumbnailUrl'] as String?,
      hidden: json['hidden'] == true,
    );
  }
}

class ModelLibrary {
  ModelLibrary(this.directory, {HttpClient? httpClient})
    : _httpClient = httpClient ?? HttpClient();

  final Directory directory;
  final HttpClient _httpClient;
  final List<SavedModel> _models = <SavedModel>[];

  File get _indexFile => File('${directory.path}/index.json');

  /// Newest first.
  List<SavedModel> get models => List<SavedModel>.unmodifiable(_models);

  Future<void> load() async {
    await directory.create(recursive: true);
    if (!await _indexFile.exists()) return;
    try {
      final decoded = jsonDecode(await _indexFile.readAsString());
      if (decoded is List) {
        for (final item in decoded) {
          final model = SavedModel.tryFromJson(item);
          if (model != null &&
              await File('${directory.path}/${model.fileName}').exists()) {
            _models.add(model);
          }
        }
      }
    } catch (error) {
      stdout.writeln('[library] could not read index.json: $error');
    }
  }

  /// Downloads [glbUrl] and records it. Returns the saved entry.
  Future<SavedModel> save({
    required String id,
    required String prompt,
    required String glbUrl,
    List<String> facts = const <String>[],
    String? factsSource,
    String? thumbnailUrl,
  }) async {
    final fileName = '$id.glb';
    final file = File('${directory.path}/$fileName');
    try {
      final request = await _httpClient.getUrl(Uri.parse(glbUrl));
      final response = await request.close();
      if (response.statusCode >= 400) {
        throw HttpException(
          'Model download failed with HTTP ${response.statusCode}.',
        );
      }
      await response.pipe(file.openWrite());
    } on HandshakeException catch (error) {
      // Dart reads the Windows certificate store directly and does not fetch
      // missing roots the way Windows apps do (fal's file host uses the
      // SSL.com ECC 2022 root). Windows' curl.exe does, so retry with it.
      if (!Platform.isWindows) rethrow;
      stdout.writeln(
        '[library] TLS check failed in Dart, retrying with curl.exe: '
        '${error.message}',
      );
      final result = await Process.run('curl.exe', <String>[
        '--fail',
        '--silent',
        '--show-error',
        '--location',
        '--retry',
        '2',
        '--output',
        file.path,
        glbUrl,
      ]);
      if (result.exitCode != 0) {
        throw HttpException(
          'Model download failed (curl exit ${result.exitCode}): '
                  '${result.stderr}'
              .trim(),
        );
      }
    }

    final model = SavedModel(
      id: id,
      prompt: prompt,
      fileName: fileName,
      createdAt: DateTime.now().toUtc(),
      facts: facts,
      factsSource: factsSource,
      thumbnailUrl: thumbnailUrl,
    );
    _models.removeWhere((m) => m.id == id);
    _models.insert(0, model);
    await _writeIndex();
    return model;
  }

  /// Returns the GLB file for a request path segment, or null if unknown.
  /// Only files listed in the index are served.
  File? fileFor(String fileName) {
    final known = _models.any((m) => m.fileName == fileName);
    if (!known) return null;
    return File('${directory.path}/$fileName');
  }

  Future<void> _writeIndex() async {
    await _indexFile.writeAsString(
      const JsonEncoder.withIndent(
        '  ',
      ).convert(_models.map((m) => m.toJson()).toList()),
      flush: true,
    );
  }
}

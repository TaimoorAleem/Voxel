import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'meshy_proxy_client.dart';

/// One saved model kept on the phone: its GLB file name plus the lesson
/// facts, so it still works when the Voxel server is down.
class CachedModel {
  const CachedModel({
    required this.id,
    required this.prompt,
    required this.fileName,
    this.facts = const <String>[],
    this.factsSource,
    this.createdAt,
    this.sourceUrl,
    this.hidden = false,
  });

  final String id;
  final String prompt;

  /// GLB file name inside the cache folder.
  final String fileName;
  final List<String> facts;
  final String? factsSource;
  final String? createdAt;

  /// Server URL the GLB was downloaded from.
  final String? sourceUrl;

  /// See [SavedModel.hidden].
  final bool hidden;

  /// A safe file name for a model id.
  static String fileNameFor(String id) =>
      '${id.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_')}.glb';

  factory CachedModel.fromSaved(SavedModel model, {String? fileName}) =>
      CachedModel(
        id: model.id,
        prompt: model.prompt,
        fileName: fileName ?? fileNameFor(model.id),
        facts: model.facts,
        factsSource: model.factsSource,
        createdAt: model.createdAt,
        sourceUrl: model.glbUrl,
        hidden: model.hidden,
      );

  /// This entry with the latest prompt, facts and date from the server.
  /// Keeps the cached facts if the server has none for it.
  CachedModel updatedFrom(SavedModel model) {
    final hasFacts = model.facts.isNotEmpty;
    return CachedModel(
      id: id,
      prompt: model.prompt,
      fileName: fileName,
      facts: hasFacts ? model.facts : facts,
      factsSource: hasFacts ? model.factsSource : factsSource,
      createdAt: model.createdAt ?? createdAt,
      sourceUrl: model.glbUrl,
      hidden: model.hidden,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'prompt': prompt,
    'fileName': fileName,
    'facts': facts,
    'factsSource': factsSource,
    'createdAt': createdAt,
    'sourceUrl': sourceUrl,
    if (hidden) 'hidden': true,
  };

  static CachedModel? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final prompt = json['prompt'];
    final fileName = json['fileName'];
    if (id is! String || prompt is! String || fileName is! String) {
      return null;
    }
    // Never let an index entry point outside the cache folder.
    if (fileName.contains('/') ||
        fileName.contains(r'\') ||
        fileName.contains('..')) {
      return null;
    }
    final facts = json['facts'];
    final factsSource = json['factsSource'];
    final createdAt = json['createdAt'];
    final sourceUrl = json['sourceUrl'];
    return CachedModel(
      id: id,
      prompt: prompt,
      fileName: fileName,
      facts: facts is List
          ? facts.whereType<String>().toList(growable: false)
          : const <String>[],
      factsSource: factsSource is String ? factsSource : null,
      createdAt: createdAt is String ? createdAt : null,
      sourceUrl: sourceUrl is String ? sourceUrl : null,
      hidden: json['hidden'] == true,
    );
  }

  bool sameAs(CachedModel other) =>
      jsonEncode(toJson()) == jsonEncode(other.toJson());
}

/// Updates cached entries with the server's latest data. Models the server
/// no longer lists are kept: the phone copy is the backup. Models not yet
/// cached are not added here; they are added once their GLB is downloaded.
List<CachedModel> mergeServerMetadata(
  List<CachedModel> cached,
  List<SavedModel> server,
) {
  final byId = <String, SavedModel>{
    for (final model in server) model.id: model,
  };
  return <CachedModel>[
    for (final entry in cached)
      if (byId[entry.id] case final model?) entry.updatedFrom(model) else entry,
  ];
}

/// Saved models stored in the app documents folder: one GLB per model and
/// an `index.json` with the prompt and facts.
///
/// Every operation is best effort. Failures are swallowed so the library
/// always falls back to what the server says (or the offline message).
class ModelCache {
  ModelCache({
    required Future<Directory> Function() directory,
    HttpClient Function()? httpClientFactory,
    this.connectTimeout = const Duration(seconds: 10),
    this.responseTimeout = const Duration(seconds: 20),
    this.idleTimeout = const Duration(seconds: 30),
  }) : _directory = directory,
       _httpClientFactory = httpClientFactory ?? HttpClient.new;

  /// The app wide cache, shared by every generator screen so downloads
  /// carry on (and never run twice) across page visits.
  static final ModelCache instance = ModelCache(
    directory: () async {
      final documents = await getApplicationDocumentsDirectory();
      return Directory(
        '${documents.path}${Platform.pathSeparator}voxel_models',
      );
    },
  );

  static const String indexFileName = 'index.json';

  final Future<Directory> Function() _directory;
  final HttpClient Function() _httpClientFactory;
  final Duration connectTimeout;
  final Duration responseTimeout;

  /// Longest wait for the next chunk of a download.
  final Duration idleTimeout;

  Future<Directory>? _directoryFuture;
  Future<void> _syncQueue = Future<void>.value();

  Future<Directory> _cacheDirectory() {
    return _directoryFuture ??= () async {
      try {
        final directory = await _directory();
        await directory.create(recursive: true);
        return directory;
      } catch (_) {
        _directoryFuture = null;
        rethrow;
      }
    }();
  }

  File _fileIn(Directory directory, String name) =>
      File('${directory.path}${Platform.pathSeparator}$name');

  /// Every index entry, whether or not its GLB is present.
  Future<List<CachedModel>> readIndex() async {
    try {
      final file = _fileIn(await _cacheDirectory(), indexFileName);
      if (!await file.exists()) return const <CachedModel>[];
      final decoded = jsonDecode(await file.readAsString());
      final models = decoded is Map ? decoded['models'] : null;
      if (models is! List) return const <CachedModel>[];
      return models
          .map(CachedModel.fromJson)
          .whereType<CachedModel>()
          .toList(growable: false);
    } catch (_) {
      return const <CachedModel>[];
    }
  }

  /// Writes the index to a temp file first, then renames it over the old
  /// one, so a crash mid write never leaves a broken index.
  Future<void> writeIndex(List<CachedModel> models) async {
    final directory = await _cacheDirectory();
    final file = _fileIn(directory, indexFileName);
    final temp = _fileIn(directory, '$indexFileName.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'models': models.map((model) => model.toJson()).toList(),
      }),
      flush: true,
    );
    await temp.rename(file.path);
  }

  /// Index entries whose GLB is on the phone.
  Future<List<CachedModel>> cachedEntries() async {
    try {
      final directory = await _cacheDirectory();
      final present = <CachedModel>[];
      for (final entry in await readIndex()) {
        if (await _hasFile(_fileIn(directory, entry.fileName))) {
          present.add(entry);
        }
      }
      return present;
    } catch (_) {
      return const <CachedModel>[];
    }
  }

  /// The models saved on this phone, newest first, ready to place from
  /// their local files. Empty if there are none or the cache is unreadable.
  Future<List<SavedModel>> offlineModels() async {
    try {
      final directory = await _cacheDirectory();
      final entries = (await cachedEntries()).toList()
        ..sort((a, b) => _createdAtOf(b).compareTo(_createdAtOf(a)));
      return <SavedModel>[
        for (final entry in entries)
          SavedModel(
            id: entry.id,
            prompt: entry.prompt,
            glbUrl: entry.sourceUrl ?? _fileUri(directory, entry.fileName),
            facts: entry.facts,
            factsSource: entry.factsSource,
            createdAt: entry.createdAt,
            localFileUri: _fileUri(directory, entry.fileName),
            hidden: entry.hidden,
          ),
      ];
    } catch (_) {
      return const <SavedModel>[];
    }
  }

  /// The server's list, with the phone copy attached to each model that
  /// has one. Returns [models] unchanged if the cache is unreadable.
  Future<List<SavedModel>> withLocalCopies(List<SavedModel> models) async {
    try {
      final directory = await _cacheDirectory();
      final byId = <String, CachedModel>{
        for (final entry in await cachedEntries()) entry.id: entry,
      };
      return <SavedModel>[
        for (final model in models)
          if (byId[model.id] case final entry?)
            model.withLocalFile(_fileUri(directory, entry.fileName))
          else
            model,
      ];
    } catch (_) {
      return models;
    }
  }

  /// `file://` URI of the phone copy of model [id], or null.
  Future<String?> localFileUriFor(String id) async {
    try {
      final directory = await _cacheDirectory();
      for (final entry in await cachedEntries()) {
        if (entry.id == id) return _fileUri(directory, entry.fileName);
      }
    } catch (_) {
      // Fall back to the server URL.
    }
    return null;
  }

  /// Refreshes cached facts from [serverModels] and downloads every GLB not
  /// yet on the phone, one at a time. Runs after any sync already in
  /// progress. Never throws. [onCached] fires for each finished download.
  Future<void> sync(
    List<SavedModel> serverModels, {
    void Function(SavedModel model)? onCached,
  }) {
    final next = _syncQueue.then((_) async {
      try {
        await _syncNow(serverModels, onCached);
      } catch (_) {
        // Best effort: try again on the next library load.
      }
    });
    _syncQueue = next;
    return next;
  }

  Future<void> _syncNow(
    List<SavedModel> serverModels,
    void Function(SavedModel model)? onCached,
  ) async {
    final directory = await _cacheDirectory();
    final before = await readIndex();
    var index = mergeServerMetadata(before, serverModels);
    var changed = false;
    for (var i = 0; i < index.length; i++) {
      if (!index[i].sameAs(before[i])) changed = true;
    }
    if (changed) await writeIndex(index);

    for (final model in serverModels) {
      final existing = index.where((entry) => entry.id == model.id);
      final entry = existing.isEmpty
          ? CachedModel.fromSaved(model)
          : existing.first;
      final file = _fileIn(directory, entry.fileName);
      if (existing.isNotEmpty && await _hasFile(file)) continue;

      if (!await _hasFile(file)) {
        final url = Uri.tryParse(model.glbUrl);
        if (url == null || !url.hasScheme) continue;
        try {
          await download(url, file);
        } catch (_) {
          continue;
        }
      }

      index = <CachedModel>[
        ...index.where((other) => other.id != model.id),
        entry,
      ];
      await writeIndex(index);
      onCached?.call(model.withLocalFile(_fileUri(directory, entry.fileName)));
    }
  }

  /// Downloads [url] to [target]. Bytes go to a `.part` file that is only
  /// renamed to [target] once the whole GLB arrived, so a partial download
  /// never counts as cached.
  Future<void> download(Uri url, File target) async {
    final temp = File('${target.path}.part');
    final client = _httpClientFactory()..connectionTimeout = connectTimeout;
    try {
      final request = await client
          .getUrl(url)
          .timeout(connectTimeout + const Duration(seconds: 2));
      final response = await request.close().timeout(responseTimeout);
      if (response.statusCode != HttpStatus.ok) {
        unawaited(response.drain<void>().catchError((_) {}));
        throw HttpException('HTTP ${response.statusCode}', uri: url);
      }

      final header = <int>[];
      var written = 0;
      final sink = temp.openWrite();
      try {
        await for (final chunk in response.timeout(idleTimeout)) {
          if (header.length < 4) {
            header.addAll(chunk.take(4 - header.length));
          }
          sink.add(chunk);
          written += chunk.length;
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (response.contentLength >= 0 && written != response.contentLength) {
        throw HttpException('Incomplete download', uri: url);
      }
      if (!_isGlbHeader(header)) {
        throw const FormatException('Not a GLB file');
      }
      await temp.rename(target.path);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {
        // Overwritten by the next attempt.
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  static bool _isGlbHeader(List<int> header) =>
      header.length == 4 &&
      header[0] == 0x67 && // g
      header[1] == 0x6C && // l
      header[2] == 0x54 && // T
      header[3] == 0x46; // F

  static Future<bool> _hasFile(File file) async {
    try {
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  String _fileUri(Directory directory, String fileName) =>
      Uri.file(_fileIn(directory, fileName).path).toString();

  static DateTime _createdAtOf(CachedModel entry) =>
      DateTime.tryParse(entry.createdAt ?? '') ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

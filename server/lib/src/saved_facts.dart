import 'dart:convert';
import 'dart:io';

import 'lesson_facts.dart';

/// Gives the facts an AI wrote earlier when someone asks for a planet, and
/// asks [_inner] for every other topic.
///
/// A fact check finds each fact by its exact words, so only saved facts can be
/// checked against the curriculum.
class SavedFactsProvider implements FactsProvider {
  SavedFactsProvider(List<LessonFacts> saved, this._inner)
    : _saved = <String, LessonFacts>{
        for (final facts in saved) facts.topic.toLowerCase(): facts,
      };

  final Map<String, LessonFacts> _saved;
  final FactsProvider _inner;

  /// Reads a list of `{topic, facts, source}` from [file].
  static List<LessonFacts> read(File file) => <LessonFacts>[
    for (final item in jsonDecode(file.readAsStringSync()) as List<Object?>)
      if (item case {
        'topic': final String topic,
        'facts': final List<Object?> facts,
        'source': final String source,
      })
        LessonFacts(
          topic: topic,
          facts: facts.cast<String>().toList(growable: false),
          source: source,
        ),
  ];

  /// Words that do not change which planet a prompt asks for.
  static const Set<String> _plainWords = <String>{
    'a', 'an', 'the', 'our', 'of', 'in', 'from', 'with', 'its', 'and', //
    'planet', 'solar', 'system', 'model', '3d', 'realistic', 'detailed',
    'ring', 'rings', 'red', 'blue', 'pale', 'gas', 'ice', 'giant', 'dwarf',
    'smooth', 'ball', 'one', 'flat', 'no',
  };

  @override
  String get name => _inner.name;

  @override
  Future<LessonFacts> factsFor(String topic) async =>
      _savedFor(topic) ?? await _inner.factsFor(topic);

  /// The saved facts, if [topic] is one planet and nothing else. "Saturn V
  /// rocket" and "Mars rover" are other topics.
  LessonFacts? _savedFor(String topic) {
    final words = topic
        .toLowerCase()
        .split(RegExp('[^a-z0-9]+'))
        .where((word) => word.isNotEmpty && !_plainWords.contains(word))
        .toSet();
    return words.length == 1 ? _saved[words.single] : null;
  }
}

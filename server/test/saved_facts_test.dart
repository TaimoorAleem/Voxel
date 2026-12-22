import 'dart:io';

import 'package:test/test.dart';
import 'package:genai_server/src/lesson_facts.dart';
import 'package:genai_server/src/saved_facts.dart';

class _Live implements FactsProvider {
  final List<String> asked = <String>[];

  @override
  String get name => 'live';

  @override
  Future<LessonFacts> factsFor(String topic) async {
    asked.add(topic);
    return LessonFacts(topic: topic, facts: const ['Live'], source: 'live');
  }
}

void main() {
  final saved = SavedFactsProvider.read(File('saved_facts.json'));

  test('every planet and Pluto has six saved facts and says who wrote them', () {
    expect(saved.map((facts) => facts.topic), [
      'Mercury', 'Venus', 'Earth', 'Mars', //
      'Jupiter', 'Saturn', 'Uranus', 'Neptune', 'Pluto',
    ]);
    for (final facts in saved) {
      expect(facts.facts, hasLength(6), reason: facts.topic);
      expect(facts.source, startsWith('Google Gemini'));
    }
  });

  test('a planet gets its saved facts, however it is asked for', () async {
    final live = _Live();
    final provider = SavedFactsProvider(saved, live);
    for (final (prompt, planet) in [
      ('Jupiter', 'Jupiter'),
      ('the planet mercury', 'Mercury'),
      ('Planet Earth', 'Earth'),
      ('Saturn with its rings', 'Saturn'),
      (' a realistic 3D model of Mars. ', 'Mars'),
      ('Realistic dwarf planet Pluto', 'Pluto'),
      ('Planet Uranus, smooth pale blue ball, no rings', 'Uranus'),
      ('Planet Saturn with one flat ring', 'Saturn'),
    ]) {
      expect((await provider.factsFor(prompt)).topic, planet, reason: prompt);
    }
    expect(live.asked, isEmpty);
  });

  test('other topics are written live', () async {
    final live = _Live();
    final provider = SavedFactsProvider(saved, live);
    const prompts = [
      'Saturn V rocket', 'Saturn V', 'Mars rover', 'Pluto the dog', //
      'the solar system', 'Earth and Mars', 'a red panda',
    ];
    for (final prompt in prompts) {
      expect((await provider.factsFor(prompt)).source, 'live', reason: prompt);
    }
    expect(live.asked, prompts);
    expect(provider.name, 'live');
  });
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genai/main.dart';

/// The IBM Carbon colours Voxel uses, without their opacity.
const _ibmPalette = <int>{
  0x000000, 0xFFFFFF, // black and white
  0xF4F4F4, 0xE0E0E0, 0xC6C6C6, 0xA8A8A8, 0x8D8D8D, // Gray 10 to 50
  0x525252, 0x393939, 0x262626, 0x161616, // Gray 70 to 100
  0xA6C8FF, 0x78A9FF, 0x0F62FE, 0x0043CE, 0x002D9C, 0x001141, // Blue
  0xFF8389, 0x42BE65, 0xF1C21B, // Red 40, Green 40 and Yellow 30
};

void main() {
  test('every colour in the app is from the IBM palette', () {
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    for (final file in files) {
      final code = file.readAsStringSync();
      for (final m in RegExp('0x[0-9A-Fa-f]{8}').allMatches(code)) {
        final rgb = int.parse(m.group(0)!) & 0xFFFFFF;
        expect(_ibmPalette, contains(rgb), reason: '${file.path} ${m[0]}');
      }
      // Other Material colours are not IBM's, and see through whites are
      // Carbon grays instead.
      expect(
        RegExp(
          r'Colors\.(?!white\b|black\b|black26\b|transparent\b)\w+',
        ).allMatches(code).map((m) => m[0]),
        isEmpty,
        reason: file.path,
      );
    }
  });

  testWidgets('Material widgets take their colours from the IBM palette', (
    tester,
  ) async {
    await tester.pumpWidget(const GenaiApp(showTitle: false));
    final colors = Theme.of(tester.element(find.text('VOXEL'))).colorScheme;
    for (final color in <Color>[
      colors.primary, colors.onPrimary, colors.primaryContainer, //
      colors.secondary, colors.secondaryContainer, colors.tertiary,
      colors.surface, colors.onSurface, colors.onSurfaceVariant,
      colors.surfaceContainerHigh, colors.surfaceContainerHighest,
      colors.outline, colors.outlineVariant, colors.error,
      colors.inverseSurface, colors.onInverseSurface,
    ]) {
      expect(_ibmPalette, contains(color.toARGB32() & 0xFFFFFF));
    }
  });
}

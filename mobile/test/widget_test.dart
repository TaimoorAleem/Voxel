import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:genai/rocket_parts.dart';
import 'package:genai/src/ar_meshy_page.dart';
import 'package:genai/src/meshy_proxy_client.dart';
import 'package:genai/src/voxel_ui.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(child: SizedBox(width: 360, height: 600, child: child)),
  ),
);

void main() {
  testWidgets('prompt panel disables generation while a job is running', (
    WidgetTester tester,
  ) async {
    final controller = TextEditingController(text: 'a carved obsidian fox');
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      _host(
        MeshyPromptPanel(
          promptController: controller,
          stageLabel: 'Painting textures',
          isGenerating: true,
          progress: 0.7,
          onGenerate: null,
        ),
      ),
    );

    expect(find.text('CREATE A 3D MODEL'), findsOneWidget);
    expect(find.text('Painting textures'), findsOneWidget);
    expect(find.text('GENERATING...'), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.byWidgetPredicate((widget) => widget is FilledButton),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('prompt panel lists saved models', (WidgetTester tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    SavedModel? picked;

    await tester.pumpWidget(
      _host(
        MeshyPromptPanel(
          promptController: controller,
          stageLabel: 'Describe any object',
          isGenerating: false,
          onGenerate: null,
          savedModels: const <SavedModel>[
            SavedModel(id: '1', prompt: 'a jade fox', glbUrl: 'http://x/1.glb'),
          ],
          onUseSaved: (model) => picked = model,
        ),
      ),
    );

    await tester.tap(find.text('a jade fox'));
    expect(picked?.id, '1');
  });

  testWidgets('facts panel shows watsonx badge and facts', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const FactsPanel(
          topic: 'Saturn V',
          facts: <String>['First fact.', 'Second fact.'],
          source: 'IBM watsonx.ai (ibm/granite-4-h-small)',
        ),
      ),
    );

    expect(find.text('SATURN V'), findsOneWidget);
    expect(find.text('IBM watsonx.ai · granite-4-h-small'), findsOneWidget);
    expect(find.text('First fact.'), findsOneWidget);
  });

  testWidgets('badge credits Langflow when facts came through the flow', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const WatsonxBadge(
          source: 'Langflow + IBM watsonx.ai (ibm/granite-4-h-small)',
        ),
      ),
    );

    expect(
      find.text('Langflow + IBM watsonx.ai · granite-4-h-small'),
      findsOneWidget,
    );
  });

  test('Saturn V parts include the IBM built Instrument Unit', () {
    final iu = kRocketParts.where((p) => p.id == 'instrument_unit');
    expect(iu, hasLength(1));
    expect(iu.single.details, contains('IBM'));
    expect(
      kRocketParts.map((p) => p.id),
      isNot(contains('landing_legs')),
    );
  });
}

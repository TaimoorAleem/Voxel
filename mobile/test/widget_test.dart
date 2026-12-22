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

  testWidgets('library lists saved models and picks one', (
    WidgetTester tester,
  ) async {
    SavedModel? picked;

    await tester.pumpWidget(
      _host(
        ModelLibraryPanel(
          models: const <SavedModel>[
            SavedModel(id: '1', prompt: 'a jade fox', glbUrl: 'http://x/1.glb'),
          ],
          onSelect: (model) => picked = model,
          onRefresh: () {},
        ),
      ),
    );

    expect(find.text('MODEL LIBRARY (1)'), findsOneWidget);
    await tester.tap(find.text('a jade fox'));
    expect(picked?.id, '1');
  });

  testWidgets('library stays visible with an empty state', (
    WidgetTester tester,
  ) async {
    var refreshed = 0;
    await tester.pumpWidget(
      _host(
        ModelLibraryPanel(
          models: const <SavedModel>[],
          onRefresh: () => refreshed++,
        ),
      ),
    );

    expect(find.text('MODEL LIBRARY'), findsOneWidget);
    expect(
      find.text('No saved models yet. Generated models appear here.'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Refresh library'));
    expect(refreshed, 1);
  });

  testWidgets('library shows loading and offline states', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(const ModelLibraryPanel(models: <SavedModel>[], loading: true)),
    );
    expect(find.text('Loading saved models...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pumpWidget(
      _host(
        ModelLibraryPanel(
          models: const <SavedModel>[],
          error: 'Cannot reach the Voxel server at http://localhost:8080.',
          onRefresh: () {},
        ),
      ),
    );
    expect(
      find.text("Can't reach the Voxel server. Tap refresh to try again."),
      findsOneWidget,
    );
    expect(find.byTooltip('Refresh library'), findsOneWidget);
  });

  testWidgets('offline library shows the models saved on this phone', (
    WidgetTester tester,
  ) async {
    SavedModel? picked;
    const cached = SavedModel(
      id: 'p1',
      prompt: 'a red panda',
      glbUrl: 'http://localhost:8080/models/p1.glb',
      facts: <String>['Red pandas eat bamboo.'],
      localFileUri: 'file:///data/voxel_models/p1.glb',
    );
    await tester.pumpWidget(
      _host(
        ModelLibraryPanel(
          models: const <SavedModel>[cached],
          error: 'Cannot reach the Voxel server at http://localhost:8080.',
          activeUrl: cached.localFileUri,
          onSelect: (model) => picked = model,
          onRefresh: () {},
        ),
      ),
    );

    expect(find.text('MODEL LIBRARY (1)'), findsOneWidget);
    expect(find.text(kOfflineLibraryNote), findsOneWidget);
    expect(
      find.text("Can't reach the Voxel server. Tap refresh to try again."),
      findsNothing,
    );
    expect(find.byIcon(Icons.offline_pin_rounded), findsOneWidget);
    expect(find.byTooltip('Refresh library'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('a red panda'));
    expect(picked?.placementUrl, 'file:///data/voxel_models/p1.glb');
    expect(picked?.facts, <String>['Red pandas eat bamboo.']);
    expect(kOfflineLibraryNote.contains(' - '), isFalse);
  });

  testWidgets('library shows the server status line', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const ModelLibraryPanel(
          models: <SavedModel>[],
          serverStatus: 'Connected to 10.19.34.86',
          serverConnected: true,
        ),
      ),
    );
    expect(find.text('Connected to 10.19.34.86'), findsOneWidget);
    expect(find.byIcon(Icons.wifi_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      _host(
        const ModelLibraryPanel(
          models: <SavedModel>[],
          error: "Can't find the Voxel server on this network.",
          serverStatus: 'Looking for the Voxel server...',
        ),
      ),
    );
    expect(find.text('Looking for the Voxel server...'), findsOneWidget);
    expect(find.byIcon(Icons.wifi_find_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offline note replaces the status line', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const ModelLibraryPanel(
          models: <SavedModel>[
            SavedModel(
              id: 'p1',
              prompt: 'a red panda',
              glbUrl: 'http://10.19.34.86:8080/models/p1.glb',
              localFileUri: 'file:///data/voxel_models/p1.glb',
            ),
          ],
          error: "Can't find the Voxel server on this network.",
          serverStatus: 'Looking for the Voxel server...',
        ),
      ),
    );
    expect(find.text(kOfflineLibraryNote), findsOneWidget);
    expect(find.text('Looking for the Voxel server...'), findsNothing);
    expect(tester.takeException(), isNull);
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
    expect(find.text('Facts generated by IBM Granite'), findsOneWidget);
    expect(find.text('First fact.'), findsOneWidget);
  });

  testWidgets('badge credits Granite when facts came through Langflow', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const WatsonxBadge(
          source: 'Langflow + IBM watsonx.ai (ibm/granite-4-h-small)',
        ),
      ),
    );

    expect(find.text('Facts generated by IBM Granite'), findsOneWidget);
  });

  testWidgets('badge credits Gemini when Gemini wrote the facts', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      _host(const WatsonxBadge(source: 'Google Gemini (gemini-helium)')),
    );
    expect(find.text('Facts generated by Gemini'), findsOneWidget);
    expect(find.textContaining('IBM'), findsNothing);
  });

  testWidgets('badge does not guess who wrote the facts', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(_host(const WatsonxBadge()));
    expect(find.text('Facts generated by AI'), findsOneWidget);
  });

  test('Saturn V parts include the IBM built Instrument Unit', () {
    final iu = kRocketParts.where((p) => p.id == 'instrument_unit');
    expect(iu, hasLength(1));
    expect(iu.single.details, contains('IBM'));
    expect(kRocketParts.map((p) => p.id), isNot(contains('landing_legs')));
  });
}

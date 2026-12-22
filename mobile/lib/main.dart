import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/home/home_page.dart';
import 'src/home/title_screen.dart';
import 'src/server_locator.dart';
import 'src/voxel_ui.dart';

// ---------------------------------------------------------------------------
// Main entry point & App root
// ---------------------------------------------------------------------------

const _backgroundColor = kVoxelBackground;
const _lightColor = kVoxelLight;

/// IBM Carbon colours for text fields, sliders, tooltips and other Material
/// widgets, which would otherwise mix their own shades from one blue.
const _ibmColors = ColorScheme.dark(
  primary: kVoxelPrimary,
  onPrimary: kVoxelBackground,
  primaryContainer: kIbmBlue,
  onPrimaryContainer: Colors.white,
  secondary: kVoxelLight,
  onSecondary: kVoxelBackground,
  secondaryContainer: kVoxelLayer,
  onSecondaryContainer: kVoxelText,
  tertiary: kVoxelLight,
  onTertiary: kVoxelBackground,
  error: kVoxelError,
  onError: kVoxelBackground,
  surface: kVoxelBackground,
  onSurface: kVoxelText,
  onSurfaceVariant: kVoxelTextSoft,
  surfaceContainerLowest: kVoxelBackground,
  surfaceContainerLow: Color(0xFF262626),
  surfaceContainer: Color(0xFF262626),
  surfaceContainerHigh: Color(0xFF262626),
  surfaceContainerHighest: kVoxelLayer,
  outline: Color(0xFF8D8D8D),
  outlineVariant: kVoxelBorder,
  inverseSurface: kVoxelText,
  onInverseSurface: kVoxelBackground,
  inversePrimary: kIbmBlue,
  surfaceTint: Colors.transparent,
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  // Finds the Voxel server on the network in the background.
  ServerLocator.instance.start();
  runApp(const GenaiApp());
}

class GenaiApp extends StatelessWidget {
  const GenaiApp({super.key, this.showTitle = true});

  /// Opens on the animated title screen (tap to reach the home page).
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Voxel',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: _ibmColors,
        useMaterial3: true,
        scaffoldBackgroundColor: _backgroundColor,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          titleTextStyle: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2,
          ),
        ),
        textTheme: Theme.of(context).textTheme.apply(
          fontFamily: 'RobotoMono',
          bodyColor: _lightColor,
          displayColor: Colors.white,
        ),
      ),
      home: showTitle ? const TitleScreen(next: HomePage()) : const HomePage(),
    );
  }
}

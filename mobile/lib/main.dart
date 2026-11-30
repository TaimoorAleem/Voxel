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
const _primaryColor = kVoxelPrimary;
const _lightColor = kVoxelLight;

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
        colorScheme: ColorScheme.fromSeed(
          seedColor: _primaryColor,
          brightness: Brightness.dark,
        ),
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
      home: showTitle
          ? const TitleScreen(next: HomePage())
          : const HomePage(),
    );
  }
}

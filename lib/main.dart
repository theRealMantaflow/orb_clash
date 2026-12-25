import 'package:flame/game.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'src/config.dart';
import 'src/orbit_clash_game.dart';
import 'src/ui/controls_overlay.dart';
import 'src/ui/match_hud.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  runApp(const OrbitClashApp());
}

class OrbitClashApp extends StatefulWidget {
  const OrbitClashApp({super.key});

  @override
  State<OrbitClashApp> createState() => _OrbitClashAppState();
}

class _OrbitClashAppState extends State<OrbitClashApp> {
  late final OrbitClashGame _game = OrbitClashGame();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Orbit Clash',
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: GameConfig.backgroundColor,
      ),
      home: Scaffold(
        backgroundColor: GameConfig.voidColor,
        body: GameWidget<OrbitClashGame>(
          game: _game,
          initialActiveOverlays: const [
            GameConfig.controlsOverlayId,
            GameConfig.matchHudOverlayId,
          ],
          overlayBuilderMap: {
            GameConfig.controlsOverlayId: (context, game) =>
                ControlsOverlay(game: game),
            GameConfig.matchHudOverlayId: (context, game) =>
                MatchHud(game: game),
            GameConfig.matchEndOverlayId: (context, game) =>
                MatchEndOverlay(game: game),
          },
        ),
      ),
    );
  }
}

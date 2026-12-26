import 'package:flame/game.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'src/config.dart';
import 'src/orbit_clash_game.dart';
import 'src/services/storage_service.dart';
import 'src/ui/controls_overlay.dart';
import 'src/ui/help_overlay.dart';
import 'src/ui/main_menu_overlay.dart';
import 'src/ui/match_hud.dart';
import 'src/ui/settings_overlay.dart';
import 'src/ui/shop_overlay.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  final storage = await StorageService.init();

  runApp(OrbitClashApp(storage: storage));
}

class OrbitClashApp extends StatefulWidget {
  const OrbitClashApp({super.key, required this.storage});

  final StorageService storage;

  @override
  State<OrbitClashApp> createState() => _OrbitClashAppState();
}

class _OrbitClashAppState extends State<OrbitClashApp> {
  late final OrbitClashGame _game = OrbitClashGame(storage: widget.storage);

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
            GameConfig.mainMenuOverlayId,
          ],
          overlayBuilderMap: {
            GameConfig.mainMenuOverlayId: (context, game) =>
                MainMenuOverlay(game: game),
            GameConfig.controlsOverlayId: (context, game) =>
                ControlsOverlay(game: game),
            GameConfig.matchHudOverlayId: (context, game) =>
                MatchHud(game: game),
            GameConfig.pauseOverlayId: (context, game) =>
                PauseOverlay(game: game),
            GameConfig.matchEndOverlayId: (context, game) =>
                MatchEndOverlay(game: game),
            GameConfig.helpOverlayId: (context, game) =>
                HelpOverlay(game: game),
            GameConfig.settingsOverlayId: (context, game) =>
                SettingsOverlay(game: game),
            GameConfig.shopOverlayId: (context, game) =>
                ShopOverlay(game: game),
            GameConfig.storeOverlayId: (context, game) =>
                StoreOverlay(game: game),
          },
        ),
      ),
    );
  }
}

import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flame/game.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'src/config.dart';
import 'src/orbit_clash_game.dart';
import 'src/services/ad_service.dart';
import 'src/services/audio_service.dart';
import 'src/services/cloud_sync_service.dart';
import 'src/services/haptic_service.dart';
import 'src/services/storage_service.dart';
import 'src/services/support_service.dart';
import 'src/ui/controls_overlay.dart';
import 'src/ui/help_overlay.dart';
import 'src/ui/main_menu_overlay.dart';
import 'src/ui/match_hud.dart';
import 'src/ui/revive_overlay.dart';
import 'src/ui/settings_overlay.dart';
import 'src/ui/shop_overlay.dart';
import 'src/ui/support_overlay.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  final storage = await StorageService.init();
  final audio = AudioService(storage: storage);
  await audio.init();
  final haptics = HapticService(storage: storage);
  await haptics.init();

  bool firebaseReady = false;
  try {
    await Firebase.initializeApp();
    firebaseReady = true;
  } catch (e) {
    if (kDebugMode) {
      debugPrint('Firebase.initializeApp fallback (offline/unconfigured): $e');
    }
  }

  final cloudSync = CloudSyncService(storage: storage);
  await cloudSync.init(firebaseReady: firebaseReady);
  storage.onSyncableChange = () {
    unawaited(cloudSync.syncNow());
  };

  final adService = AdService(storage: storage, audio: audio);
  unawaited(adService.init());

  final supportService = SupportService(
    storage: storage,
    cloudSync: cloudSync,
  );
  unawaited(supportService.init());

  runApp(
    OrbitClashApp(
      storage: storage,
      audio: audio,
      haptics: haptics,
      cloudSync: cloudSync,
      adService: adService,
      supportService: supportService,
    ),
  );
}

class OrbitClashApp extends StatefulWidget {
  const OrbitClashApp({
    super.key,
    required this.storage,
    required this.audio,
    required this.haptics,
    required this.cloudSync,
    required this.adService,
    required this.supportService,
  });

  final StorageService storage;
  final AudioService audio;
  final HapticService haptics;
  final CloudSyncService cloudSync;
  final AdService adService;
  final SupportService supportService;

  @override
  State<OrbitClashApp> createState() => _OrbitClashAppState();
}

class _OrbitClashAppState extends State<OrbitClashApp>
    with WidgetsBindingObserver {
  late final OrbitClashGame _game = OrbitClashGame(
    storage: widget.storage,
    audio: widget.audio,
    haptics: widget.haptics,
    cloudSync: widget.cloudSync,
    adService: widget.adService,
    supportService: widget.supportService,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        widget.audio.setAppBackgrounded(true);
      case AppLifecycleState.resumed:
        widget.audio.setAppBackgrounded(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.storage.onSyncableChange = null;
    widget.supportService.dispose();
    widget.adService.dispose();
    widget.cloudSync.dispose();
    widget.audio.dispose();
    super.dispose();
  }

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
            GameConfig.reviveOverlayId: (context, game) =>
                ReviveOverlay(game: game),
            GameConfig.helpOverlayId: (context, game) =>
                HelpOverlay(game: game),
            GameConfig.settingsOverlayId: (context, game) =>
                SettingsOverlay(game: game),
            GameConfig.shopOverlayId: (context, game) =>
                ShopOverlay(game: game),
            GameConfig.supportOverlayId: (context, game) =>
                SupportOverlay(game: game),
          },
        ),
      ),
    );
  }
}

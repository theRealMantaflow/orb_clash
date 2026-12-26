import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../orbit_clash_game.dart';
import 'skin_preview.dart';

/// Landscape-first Main Menu overlay rendered over the live drifting hex-grid
/// arena backdrop. Strictly fits 720x360dp with zero overflow or blur effects.
class MainMenuOverlay extends StatelessWidget {
  const MainMenuOverlay({super.key, required this.game});

  final OrbitClashGame game;

  @override
  Widget build(BuildContext context) {
    final storage = game.storage;

    return ListenableBuilder(
      listenable: storage,
      builder: (context, _) {
        final String bestRankText =
            storage.bestRank > 0 ? '#${storage.bestRank}' : '--';

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Column(
              children: [
                // Top bar: left stats pinned flush left, icon buttons flush right.
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CoinBadge(coins: storage.coins),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Container(
                                height: 36.0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: GameConfig.backgroundColor
                                      .withValues(alpha: 0.88),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: GameConfig.neonCyan
                                        .withValues(alpha: 0.45),
                                    width: 1.3,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.emoji_events_rounded,
                                      color: GameConfig.neonCyan,
                                      size: 14,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        'BEST ${storage.highScore}  •  RANK $bestRankText',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.orbitron(
                                          color: Colors.white
                                              .withValues(alpha: 0.92),
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _MenuIconButton(
                          icon: Icons.help_outline_rounded,
                          tooltip: 'How to Play',
                          accent: GameConfig.neonCyan,
                          onTap: game.openHelp,
                        ),
                        const SizedBox(width: 8),
                        _MenuIconButton(
                          icon: Icons.settings_rounded,
                          tooltip: 'Settings',
                          accent: Colors.white70,
                          onTap: game.openSettings,
                        ),
                      ],
                    ),
                  ],
                ),

                // Center hero area: title + animated equipped skin + PLAY.
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // Equipped skin live preview
                      SkinPreview(
                        skinId: storage.equippedSkin,
                        size: 142,
                        orbCount: storage.startingOrbs.clamp(5, 9),
                        polarity: Polarity.cyan,
                        showRing: true,
                        animate: true,
                      ),
                      const SizedBox(width: 24),
                      // Title + player tag + PLAY button
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ShaderMask(
                              shaderCallback: (bounds) {
                                return const LinearGradient(
                                  colors: [
                                    GameConfig.neonCyan,
                                    Color(0xFFFFFFFF),
                                    GameConfig.neonMagenta,
                                  ],
                                ).createShader(bounds);
                              },
                              child: Text(
                                'ORBIT CLASH',
                                maxLines: 1,
                                style: GoogleFonts.orbitron(
                                  color: Colors.white,
                                  fontSize: 32,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2.6,
                                  height: 1.05,
                                ),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '${coreSkinById(storage.equippedSkin).name.toUpperCase()}  •  ${storage.playerName.toUpperCase()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.orbitron(
                                color: Colors.white60,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.4,
                              ),
                            ),
                            const SizedBox(height: 16),
                            _PlayButton(onPressed: game.startMatch),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Bottom action bar: UPGRADES, SKINS, STORE.
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _BottomNavButton(
                      icon: Icons.upgrade_rounded,
                      label: 'UPGRADES',
                      accent: GameConfig.neonCyan,
                      onTap: () => game.openShop(initialTab: 0),
                    ),
                    const SizedBox(width: 12),
                    _BottomNavButton(
                      icon: Icons.palette_rounded,
                      label: 'SKINS',
                      accent: GameConfig.neonMagenta,
                      onTap: () => game.openShop(initialTab: 1),
                    ),
                    const SizedBox(width: 12),
                    _BottomNavButton(
                      icon: Icons.storefront_rounded,
                      label: 'STORE',
                      accent: const Color(0xFFFFD54F),
                      onTap: game.openStore,
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MenuIconButton extends StatelessWidget {
  const _MenuIconButton({
    required this.icon,
    required this.tooltip,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 36.0,
            height: 36.0,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: GameConfig.backgroundColor.withValues(alpha: 0.90),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: accent.withValues(alpha: 0.55),
                width: 1.4,
              ),
            ),
            child: Icon(icon, color: accent, size: 19),
          ),
        ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 210,
          height: 50,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: const LinearGradient(
              colors: [GameConfig.neonCyan, Color(0xFF00B8D4)],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.85),
              width: 1.8,
            ),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.play_arrow_rounded,
                color: GameConfig.voidColor,
                size: 28,
              ),
              const SizedBox(width: 6),
              Text(
                'PLAY',
                style: GoogleFonts.orbitron(
                  color: GameConfig.voidColor,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomNavButton extends StatelessWidget {
  const _BottomNavButton({
    required this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: GameConfig.backgroundColor.withValues(alpha: 0.90),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: accent.withValues(alpha: 0.72),
              width: 1.5,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: accent, size: 17),
              const SizedBox(width: 7),
              Text(
                label,
                style: GoogleFonts.orbitron(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

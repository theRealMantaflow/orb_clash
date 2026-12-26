import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../game_mode.dart';
import '../orbit_clash_game.dart';
import 'skin_preview.dart';

/// Landscape-first Main Menu overlay rendered over the live drifting hex-grid
/// arena backdrop. Strictly fits 720x360dp with zero overflow or blur effects.
class MainMenuOverlay extends StatelessWidget {
  const MainMenuOverlay({super.key, required this.game});

  final OrbitClashGame game;

  String _formatDuration(double seconds) {
    final int total = seconds.round().clamp(0, 5999);
    final int mins = total ~/ 60;
    final int secs = total % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  String _bestStatsText(GameMode mode) {
    final storage = game.storage;
    return switch (mode) {
      GameMode.battleRoyale =>
        'BEST ${storage.highScore}  •  RANK ${storage.bestRank > 0 ? '#${storage.bestRank}' : '--'}',
      GameMode.survival =>
        'BEST ${storage.survivalHighScore}  •  ${_formatDuration(storage.survivalBestTime)}',
      GameMode.team5v5 =>
        'WINS ${storage.team5v5Wins}  •  BEST ${storage.team5v5HighScore}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final storage = game.storage;

    return ListenableBuilder(
      listenable: storage,
      builder: (context, _) {
        final GameMode mode = storage.selectedMode;
        final Color modeAccent = mode.accentColor;

        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                GameConfig.voidColor.withValues(alpha: 0.50),
                GameConfig.voidColor.withValues(alpha: 0.36),
                GameConfig.voidColor.withValues(alpha: 0.50),
              ],
            ),
          ),
          child: SafeArea(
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
                              CoinBadge(
                                coins: storage.coins,
                                fillOpacity: 0.74,
                              ),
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
                                        .withValues(alpha: 0.74),
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: modeAccent.withValues(alpha: 0.55),
                                      width: 1.3,
                                    ),
                                  ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.emoji_events_rounded,
                                      color: modeAccent,
                                      size: 14,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        _bestStatsText(mode),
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

                // Center hero area: animated equipped skin + title + mode selector + PLAY.
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // Equipped skin live preview
                      SkinPreview(
                        skinId: storage.equippedSkin,
                        size: 138,
                        orbCount: storage.startingOrbs.clamp(5, 9),
                        polarity: mode == GameMode.survival
                            ? Polarity.magenta
                            : Polarity.cyan,
                        showRing: true,
                        animate: true,
                      ),
                      const SizedBox(width: 24),
                      // Title + mode selector + PLAY button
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
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 2.4,
                                  height: 1.05,
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    '${coreSkinById(storage.equippedSkin).name.toUpperCase()}  •  ${storage.playerName.toUpperCase()}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.orbitron(
                                      color: Colors.white60,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.3,
                                    ),
                                  ),
                                ),
                                if (storage.isSupporter) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0x28FF5E8E),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: const Color(0xCCFF5E8E),
                                        width: 1.0,
                                      ),
                                    ),
                                    child: const Icon(
                                      Icons.favorite_rounded,
                                      color: Color(0xFFFF5E8E),
                                      size: 10,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 10),
                            _ModeSelectorBar(
                              selectedMode: mode,
                              onSelect: game.selectMode,
                            ),
                            const SizedBox(height: 5),
                            Text(
                              mode.tagline,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.orbitron(
                                color: modeAccent.withValues(alpha: 0.92),
                                fontSize: 9.0,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                              ),
                            ),
                            const SizedBox(height: 11),
                            _PlayButton(
                              mode: mode,
                              onPressed: game.startMatch,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Bottom action bar: UPGRADES, SKINS, SUPPORT.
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
                      icon: Icons.favorite_rounded,
                      label: storage.isSupporter ? 'SUPPORTER ♥' : 'SUPPORT',
                      accent: storage.isSupporter
                          ? const Color(0xFFFFD54F)
                          : const Color(0xFFFF5E8E),
                      onTap: game.openSupport,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        );
      },
    );
  }
}

class _ModeSelectorBar extends StatelessWidget {
  const _ModeSelectorBar({
    required this.selectedMode,
    required this.onSelect,
  });

  final GameMode selectedMode;
  final ValueChanged<GameMode> onSelect;

  static const _segments = [
    (GameMode.battleRoyale, 'ROYALE'),
    (GameMode.survival, 'SURVIVAL'),
    (GameMode.team5v5, '5v5'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 286),
      height: 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: GameConfig.backgroundColor.withValues(alpha: 0.74),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 1.2,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final seg in _segments)
            Expanded(
              child: _ModeSegment(
                label: seg.$2,
                accent: seg.$1.accentColor,
                selected: selectedMode == seg.$1,
                onTap: () => onSelect(seg.$1),
              ),
            ),
        ],
      ),
    );
  }
}

class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.label,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.24)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            border: selected
                ? Border.all(color: accent, width: 1.3)
                : null,
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.orbitron(
              color: selected ? Colors.white : Colors.white60,
              fontSize: 9.2,
              fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ),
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
              color: GameConfig.backgroundColor.withValues(alpha: 0.76),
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
  const _PlayButton({
    required this.mode,
    required this.onPressed,
  });

  final GameMode mode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final List<Color> gradientColors = switch (mode) {
      GameMode.battleRoyale => const [GameConfig.neonCyan, Color(0xFF00B8D4)],
      GameMode.survival => const [GameConfig.neonMagenta, Color(0xFFC50084)],
      GameMode.team5v5 => const [Color(0xFFFFD54F), Color(0xFFFFB300)],
    };
    final Color fgColor = mode == GameMode.survival
        ? Colors.white
        : GameConfig.voidColor;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 224,
          height: 46,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(colors: gradientColors),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.85),
              width: 1.8,
            ),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.play_arrow_rounded,
                color: fgColor,
                size: 27,
              ),
              const SizedBox(width: 6),
              Text(
                'PLAY',
                style: GoogleFonts.orbitron(
                  color: fgColor,
                  fontSize: 17,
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
            color: GameConfig.backgroundColor.withValues(alpha: 0.76),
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
